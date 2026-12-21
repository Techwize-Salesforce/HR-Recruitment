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

    @InvocableMethod(
        label='Regenerate Candidate Questions'
        description='Generates a new set of questions and deletes old unanswered questions if the exam is still pending.'
    )
    public static List<RegenerateResult> regenerateQuestions(List<RegenerateRequest> requests) {
        List<RegenerateResult> results = new List<RegenerateResult>();
        for (RegenerateRequest req : requests) {
            RegenerateResult res = new RegenerateResult();
            res.success = false;
            if (req == null || req.candidateId == null) {
                res.message = 'Candidate Id is required.';
                results.add(res);
                continue;
            }
            try {
                Map<String, Object> controllerRes = ProcessResumeController.reGenerateQuestions(req.candidateId);
                res.success = controllerRes != null && controllerRes.get('status') == 'success';
                res.message = controllerRes != null ? String.valueOf(controllerRes.get('message')) : 'Questions regenerated.';
            } catch (Exception e) {
                ErrorLogService.log('RegenerateCandidateQuestionsAction', 'regenerateQuestions', e, req.candidateId);
                res.message = e.getMessage();
            }
            results.add(res);
        }
        return results;
    }
}
