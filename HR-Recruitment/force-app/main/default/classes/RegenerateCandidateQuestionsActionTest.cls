@IsTest
private class RegenerateCandidateQuestionsActionTest {

    @TestSetup
    static void setup() {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 10);
        Contact recruiter = HRTestDataFactory.createRecruiter('Test', 'Recruiter', 'recruiter@example.com');
        HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);
        HRTestDataFactory.createAiConfig('gemini', 'gemini-test', 'test-gemini-key', '');
    }

    private static Job_Description__c jd() {
        return [SELECT Id FROM Job_Description__c LIMIT 1];
    }

    @IsTest
    static void regenerateQuestions_replacesUnansweredAndHandlesErrors() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Candidate__c cand = HRTestDataFactory.createCandidate(
                'regenaction@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started'
            );
            Question_Answer__c oldQa = new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Old?', Answer__c = '');
            insert oldQa;

            HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.OK_JSON));

            RegenerateCandidateQuestionsAction.RegenerateRequest req = new RegenerateCandidateQuestionsAction.RegenerateRequest();
            req.candidateId = cand.Id;

            Test.startTest();
            List<RegenerateCandidateQuestionsAction.RegenerateResult> okRes =
                RegenerateCandidateQuestionsAction.regenerateQuestions(new List<RegenerateCandidateQuestionsAction.RegenerateRequest>{ req });
            Test.stopTest();

            System.assertEquals(true, okRes[0].success);
            System.assertEquals(0, [SELECT COUNT() FROM Question_Answer__c WHERE Id = :oldQa.Id]);
            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :cand.Id]);

            RegenerateCandidateQuestionsAction.RegenerateRequest nullReq = new RegenerateCandidateQuestionsAction.RegenerateRequest();
            List<RegenerateCandidateQuestionsAction.RegenerateResult> errRes =
                RegenerateCandidateQuestionsAction.regenerateQuestions(new List<RegenerateCandidateQuestionsAction.RegenerateRequest>{ nullReq });
            System.assertEquals(false, errRes[0].success);
        }
    }
}
