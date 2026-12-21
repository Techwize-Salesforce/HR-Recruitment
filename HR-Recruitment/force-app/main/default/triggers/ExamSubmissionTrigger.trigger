trigger ExamSubmissionTrigger on Exam_Submission__e (after insert) {
    for (Exam_Submission__e evt : Trigger.New) {
        if (String.isBlank(evt.Candidate_Id__c)) {
            continue;
        }
        try {
            Id candidateId = Id.valueOf(evt.Candidate_Id__c.trim());
            System.enqueueJob(new CandidateEvaluationQueueable(candidateId));
        } catch (Exception e) {
            ErrorLogService.log('ExamSubmissionTrigger', 'after insert', e, evt.Candidate_Id__c, 'Trigger');
            System.debug('ExamSubmissionTrigger skipped invalid Candidate_Id__c: ' + evt.Candidate_Id__c);
        }
    }
}
