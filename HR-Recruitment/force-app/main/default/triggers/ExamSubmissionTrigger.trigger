trigger ExamSubmissionTrigger on Exam_Submission__e (after insert) {
    List<Error_Log__c> errorLogs = new List<Error_Log__c>();
    for (Exam_Submission__e evt : Trigger.New) {
        if (String.isBlank(evt.Candidate_Id__c)) {
            continue;
        }
        try {
            Id candidateId = Id.valueOf(evt.Candidate_Id__c.trim());
            System.enqueueJob(new CandidateEvaluationQueueable(candidateId));
        } catch (Exception e) {
            Error_Log__c logEntry = ErrorLogService.buildLog(
                'ExamSubmissionTrigger', 'after insert', e, evt.Candidate_Id__c, 'Trigger'
            );
            if (logEntry != null) {
                errorLogs.add(logEntry);
            }
            System.debug('ExamSubmissionTrigger skipped invalid Candidate_Id__c: ' + evt.Candidate_Id__c);
        }
    }
    if (!errorLogs.isEmpty()) {
        ErrorLogService.logBatch(errorLogs);
    }
}