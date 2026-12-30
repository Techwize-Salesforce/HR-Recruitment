/**
 * RegenerateCandidateQuestionsAction
 * Invocable action for the Regenerate_Candidate_Questions Screen Flow.
 * Delegates to ProcessResumeController.reGenerateQuestions so unanswered
 * questions are replaced only while the exam is still pending.
 */
public with sharing class RegenerateCandidateQuestionsAction {

    public class RegenerateRequest {
        @InvocableVariable(label='Candidate Record Id' required=true)
        public Id candidateId;
    }

    public class RegenerateResult {
        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Message')
        public String message;
    }

    private static AuraHandledException buildAuraException(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }

    @InvocableMethod(
        label='Regenerate Candidate Questions'
        description='Generates a new set of questions and deletes old unanswered questions if the exam is still pending.'
    )
    public static List<RegenerateResult> regenerateQuestions(List<RegenerateRequest> requests) {
        List<RegenerateResult> results = new List<RegenerateResult>();
        if (requests == null || requests.isEmpty()) {
            return results;
        }

        for (Integer i = 0; i < requests.size(); i++) {
            RegenerateResult res = new RegenerateResult();
            res.success = false;
            results.add(res);
        }

        Set<Id> candidateIds = new Set<Id>();
        for (RegenerateRequest req : requests) {
            if (req != null && req.candidateId != null) {
                candidateIds.add(req.candidateId);
            }
        }

        Map<Id, Candidate__c> candidateMap = candidateIds.isEmpty()
            ? new Map<Id, Candidate__c>()
            : new Map<Id, Candidate__c>([
                SELECT Id, Candidate_Email__c, Resume_File_Name__c, Resume_Text__c, Technology_Name__c, Job_Description__c,
                       Test_Status__c, Exam_Start_Time__c,
                       Job_Description__r.Technology__r.Name, Job_Description__r.Technology__r.Number_Of_Questions__c
                FROM Candidate__c
                WHERE Id IN :candidateIds
                WITH USER_MODE
            ]);

        Map<Id, List<Question_Answer__c>> existingQaByCandidate = new Map<Id, List<Question_Answer__c>>();
        if (!candidateIds.isEmpty()) {
            for (Question_Answer__c qa : [
                SELECT Id, Candidate__c, Is_Answered__c, Answer__c
                FROM Question_Answer__c
                WHERE Candidate__c IN :candidateIds
                WITH USER_MODE
            ]) {
                if (!existingQaByCandidate.containsKey(qa.Candidate__c)) {
                    existingQaByCandidate.put(qa.Candidate__c, new List<Question_Answer__c>());
                }
                existingQaByCandidate.get(qa.Candidate__c).add(qa);
            }
        }

        Set<Id> jdIds = new Set<Id>();
        for (Candidate__c cand : candidateMap.values()) {
            if (cand.Job_Description__c != null) {
                jdIds.add(cand.Job_Description__c);
            }
        }

        Map<Id, Job_Description__c> jdMap = jdIds.isEmpty()
            ? new Map<Id, Job_Description__c>()
            : new Map<Id, Job_Description__c>([
                SELECT Id, Name, Min_Experience__c, Max_Experience__c, Education__c, Mandatory_Skills__c, Bonus_Skills__c, Description__c
                FROM Job_Description__c
                WHERE Id IN :jdIds
                WITH USER_MODE
            ]);

        Map<Id, Question_Answer__c> qaToDeleteMap = new Map<Id, Question_Answer__c>();
        List<Question_Answer__c> qaToInsert = new List<Question_Answer__c>();
        List<Error_Log__c> errorLogs = new List<Error_Log__c>();
        List<Integer> stagedResultIndices = new List<Integer>();
        Map<Integer, Integer> generatedCountByIndex = new Map<Integer, Integer>();

        // Run validations and LLM callouts before any DML so no "uncommitted work pending" occurs
        for (Integer i = 0; i < requests.size(); i++) {
            RegenerateRequest req = requests[i];
            RegenerateResult res = results[i];
            if (req == null || req.candidateId == null) {
                res.message = 'Candidate Id is required.';
                continue;
            }

            try {
                Candidate__c cand = candidateMap.get(req.candidateId);
                if (cand == null) {
                    throw buildAuraException('Candidate record not found.');
                }
                if (cand.Test_Status__c != 'Not Started') {
                    throw buildAuraException('Cannot regenerate questions because the exam has already been submitted or evaluated.');
                }
                if (cand.Exam_Start_Time__c != null) {
                    throw buildAuraException('Cannot regenerate questions because the candidate has already started the exam.');
                }

                List<Question_Answer__c> existingQuestions = existingQaByCandidate.containsKey(cand.Id)
                    ? existingQaByCandidate.get(cand.Id)
                    : new List<Question_Answer__c>();
                for (Question_Answer__c qa : existingQuestions) {
                    if (qa.Is_Answered__c == true || String.isNotBlank(qa.Answer__c)) {
                        throw buildAuraException('Cannot regenerate questions because one or more questions have already been answered.');
                    }
                }

                if (String.isBlank(cand.Resume_Text__c)) {
                    throw buildAuraException('No stored resume text for this candidate. Please re-upload the resume.');
                }

                Job_Description__c jd = cand.Job_Description__c != null ? jdMap.get(cand.Job_Description__c) : null;
                if (jd == null) {
                    throw buildAuraException('Job Description record not found for this candidate.');
                }

                Integer numQuestions = (cand.Job_Description__r != null
                    && cand.Job_Description__r.Technology__r != null
                    && cand.Job_Description__r.Technology__r.Number_Of_Questions__c != null)
                    ? Integer.valueOf(cand.Job_Description__r.Technology__r.Number_Of_Questions__c)
                    : 10;

                String jobDescriptionText = ProcessResumeController.formatJobDescription(jd);
                List<String> newQuestions = LLMQuestionService.generateQuestions(cand.Resume_Text__c, numQuestions, jobDescriptionText);

                for (Question_Answer__c oldQa : existingQuestions) {
                    qaToDeleteMap.put(oldQa.Id, oldQa);
                }
                for (String questionText : newQuestions) {
                    qaToInsert.add(new Question_Answer__c(
                        Candidate__c = cand.Id,
                        Question__c = questionText,
                        Answer__c = ''
                    ));
                }

                stagedResultIndices.add(i);
                generatedCountByIndex.put(i, newQuestions.size());
            } catch (Exception e) {
                res.success = false;
                res.message = (e instanceof AuraHandledException)
                    ? e.getMessage()
                    : 'Error re-generating questions: ' + e.getMessage();
                Error_Log__c logEntry = ErrorLogService.buildLog(
                    'RegenerateCandidateQuestionsAction', 'regenerateQuestions', e, String.valueOf(req.candidateId), 'Apex'
                );
                if (logEntry != null) {
                    errorLogs.add(logEntry);
                }
            }
        }

        if (!stagedResultIndices.isEmpty()) {
            try {
                if (!qaToDeleteMap.isEmpty()) {
                    delete as user qaToDeleteMap.values();
                }
                if (!qaToInsert.isEmpty()) {
                    insert as user qaToInsert;
                }
                for (Integer idx : stagedResultIndices) {
                    results[idx].success = true;
                    results[idx].message = generatedCountByIndex.get(idx) + ' questions re-generated successfully.';
                }
            } catch (Exception e) {
                for (Integer idx : stagedResultIndices) {
                    results[idx].success = false;
                    results[idx].message = 'Error re-generating questions: ' + e.getMessage();
                }
                Error_Log__c logEntry = ErrorLogService.buildLog(
                    'RegenerateCandidateQuestionsAction', 'regenerateQuestions', e, null, 'Apex'
                );
                if (logEntry != null) {
                    errorLogs.add(logEntry);
                }
            }
        }

        if (!errorLogs.isEmpty()) {
            ErrorLogService.logBatch(errorLogs);
        }

        return results;
    }
}