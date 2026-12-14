public without sharing class CandidateEvaluationQueueable implements Queueable, Database.AllowsCallouts {
    private Id candidateId;

    public CandidateEvaluationQueueable(Id candidateId) {
        this.candidateId = candidateId;
    }

    public void execute(QueueableContext qc) {
        if (this.candidateId == null) {
            return;
        }

        List<Candidate__c> candidates = [
            SELECT Id, Technology_Name__c
            FROM Candidate__c
            WHERE Id = :this.candidateId
            LIMIT 1
        ];
        if (candidates.isEmpty()) {
            return;
        }
        Candidate__c cand = candidates[0];

        List<Question_Answer__c> qList = [
            SELECT Id, Question__c, Answer__c
            FROM Question_Answer__c
            WHERE Candidate__c = :cand.Id
        ];
        if (qList.isEmpty()) {
            return;
        }

        List<Map<String, Object>> wrapList = new List<Map<String, Object>>();
        for (Question_Answer__c qa : qList) {
            wrapList.add(new Map<String, Object>{
                'id' => qa.Id,
                'question' => qa.Question__c,
                'answer' => qa.Answer__c
            });
        }

        LLMEvaluationService.evaluateAndSaveCandidate(
            cand.Id,
            cand.Technology_Name__c,
            JSON.serialize(wrapList)
        );
    }
}
