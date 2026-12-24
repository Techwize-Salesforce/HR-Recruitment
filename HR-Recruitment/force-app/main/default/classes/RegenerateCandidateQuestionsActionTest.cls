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

    @IsTest
    static void regenerateQuestions_handlesBulkMixedValidAndBlockedCandidates() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Candidate__c validCand1 = HRTestDataFactory.createCandidate(
                'regenbulk1@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started'
            );
            Candidate__c validCand2 = HRTestDataFactory.createCandidate(
                'regenbulk2@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started'
            );
            Candidate__c submittedCand = HRTestDataFactory.createCandidate(
                'regendone@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Submitted'
            );
            insert new List<Question_Answer__c>{
                new Question_Answer__c(Candidate__c = validCand1.Id, Question__c = 'Old 1?', Answer__c = ''),
                new Question_Answer__c(Candidate__c = validCand2.Id, Question__c = 'Old 2?', Answer__c = '')
            };

            HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.OK_JSON));

            RegenerateCandidateQuestionsAction.RegenerateRequest req1 = new RegenerateCandidateQuestionsAction.RegenerateRequest();
            req1.candidateId = validCand1.Id;
            RegenerateCandidateQuestionsAction.RegenerateRequest reqSubmitted = new RegenerateCandidateQuestionsAction.RegenerateRequest();
            reqSubmitted.candidateId = submittedCand.Id;
            RegenerateCandidateQuestionsAction.RegenerateRequest req2 = new RegenerateCandidateQuestionsAction.RegenerateRequest();
            req2.candidateId = validCand2.Id;

            Test.startTest();
            List<RegenerateCandidateQuestionsAction.RegenerateResult> res =
                RegenerateCandidateQuestionsAction.regenerateQuestions(
                    new List<RegenerateCandidateQuestionsAction.RegenerateRequest>{ req1, reqSubmitted, req2 }
                );
            Test.stopTest();

            System.assertEquals(3, res.size());
            System.assertEquals(true, res[0].success);
            System.assertEquals(false, res[1].success);
            System.assert(res[1].message.contains('already been submitted'));
            System.assertEquals(true, res[2].success);
            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :validCand1.Id]);
            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :validCand2.Id]);
            System.assert([SELECT COUNT() FROM Error_Log__c WHERE Class_or_Flow_Name__c = 'RegenerateCandidateQuestionsAction'] >= 1);
        }
    }
}