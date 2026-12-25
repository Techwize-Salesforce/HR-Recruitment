@IsTest
private class ExamPlatformControllerTest {

    @TestSetup
    static void setup() {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 10);
        Contact recruiter = HRTestDataFactory.createRecruiter('abc', 'xyz', 'abc@xyz.com');
        HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);
    }

    private static Job_Description__c jd() {
        return [SELECT Id FROM Job_Description__c LIMIT 1];
    }

    @IsTest
    static void checkCandidateEligibility_coversAllStates() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Id jdId = jd().Id;

            ExamPlatformController.VerificationCheckResult invalidEmail =
                ExamPlatformController.checkCandidateEligibility('not-an-email');
            System.assertEquals(false, invalidEmail.isEligible);

            ExamPlatformController.VerificationCheckResult unknown =
                ExamPlatformController.checkCandidateEligibility('nobody@example.com');
            System.assertEquals(false, unknown.isEligible);

            HRTestDataFactory.createCandidate('done@example.com', jdId, 'Salesforce', 'resume', 'Submitted');
            ExamPlatformController.VerificationCheckResult submitted =
                ExamPlatformController.checkCandidateEligibility('done@example.com');
            System.assertEquals(false, submitted.isEligible);

            Candidate__c expired = HRTestDataFactory.createCandidate('expired@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            expired.Verification_Code__c = '111111';
            expired.Link_Expiry_Time__c = System.now().addMinutes(-10);
            update expired;
            ExamPlatformController.VerificationCheckResult expiredRes =
                ExamPlatformController.checkCandidateEligibility('expired@example.com');
            System.assertEquals(false, expiredRes.isEligible);

            Candidate__c noCode = HRTestDataFactory.createCandidate('nocode@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            ExamPlatformController.VerificationCheckResult noCodeRes =
                ExamPlatformController.checkCandidateEligibility('nocode@example.com');
            System.assertEquals(false, noCodeRes.isEligible);

            Candidate__c future = HRTestDataFactory.createCandidate('future@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            future.Verification_Code__c = '777777';
            future.Scheduled_Exam_Time__c = System.now().addHours(2);
            future.Link_Expiry_Time__c = System.now().addHours(3);
            update future;
            ExamPlatformController.VerificationCheckResult futureRes =
                ExamPlatformController.checkCandidateEligibility('future@example.com');
            System.assertEquals(false, futureRes.isEligible);

            Candidate__c ready = HRTestDataFactory.createCandidate('ready@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            ready.Verification_Code__c = '654321';
            update ready;
            ExamPlatformController.VerificationCheckResult readyRes =
                ExamPlatformController.checkCandidateEligibility('ready@example.com');
            System.assertEquals(true, readyRes.isEligible);
        }
    }

    @IsTest
    static void verifyCode_validatesServerSide() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Candidate__c cand = HRTestDataFactory.createCandidate('verify@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');
            cand.Verification_Code__c = '123456';
            update cand;

            System.assertEquals(true, ExamPlatformController.verifyCode('verify@example.com', '123456'));
            System.assertEquals(false, ExamPlatformController.verifyCode('verify@example.com', '000000'));
            System.assertEquals(false, ExamPlatformController.verifyCode('', '123456'));
        }
    }

    @IsTest
    static void getExamDetails_requiresValidCode_andPersistsTimer() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Candidate__c cand = HRTestDataFactory.createCandidate('exam@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');
            cand.Verification_Code__c = '246810';
            update cand;
            insert new List<Question_Answer__c>{
                new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q1?', Answer__c = ''),
                new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q2?', Answer__c = '')
            };

            Boolean badCodeThrew = false;
            try {
                ExamPlatformController.getExamDetails('exam@example.com', '999999');
            } catch (AuraHandledException e) {
                badCodeThrew = true;
            }
            System.assert(badCodeThrew, 'Invalid verification code must be rejected');

            ExamPlatformController.ExamDetailsWrapper details =
                ExamPlatformController.getExamDetails('exam@example.com', '246810');
            System.assertEquals('Salesforce', details.technologyName);
            System.assertEquals(2, details.qAnDetails.size());
            System.assert(details.remainingSeconds > 0);

            Candidate__c started = [SELECT Exam_Start_Time__c FROM Candidate__c WHERE Id = :cand.Id];
            System.assertNotEquals(null, started.Exam_Start_Time__c);

            ExamPlatformController.ExamDetailsWrapper refreshed =
                ExamPlatformController.getExamDetails('exam@example.com', '246810');
            System.assert(refreshed.remainingSeconds <= details.remainingSeconds);
        }
    }

    @IsTest
    static void submitExamAnswers_savesOwnedAnswers_andBlocksIdor() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Id jdId = jd().Id;
            Candidate__c cand1 = HRTestDataFactory.createCandidate('c1@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            cand1.Verification_Code__c = '111222';
            Candidate__c cand2 = HRTestDataFactory.createCandidate('c2@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
            cand2.Verification_Code__c = '333444';
            update new List<Candidate__c>{ cand1, cand2 };

            Question_Answer__c q1 = new Question_Answer__c(Candidate__c = cand1.Id, Question__c = 'Q1?', Answer__c = '');
            Question_Answer__c qOther = new Question_Answer__c(Candidate__c = cand2.Id, Question__c = 'Other Q?', Answer__c = '');
            insert new List<Question_Answer__c>{ q1, qOther };

            String payload = JSON.serialize(new List<Map<String, String>>{
                new Map<String, String>{ 'id' => q1.Id, 'answer' => 'My valid answer' },
                new Map<String, String>{ 'id' => qOther.Id, 'answer' => 'IDOR attempt' }
            });

            HRTestDataFactory.createAiConfig('gemini', 'gemini-test', 'test-gemini-key', '');
            String evalPayload = JSON.serialize(new Map<String, Object>{
                'evaluations' => new List<Object>{
                    new Map<String, Object>{ 'questionId' => q1.Id, 'score' => 4 }
                }
            });
            HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(evalPayload));

            Test.startTest();
            ExamPlatformController.submitExamAnswers('c1@example.com', '111222', payload);
            Test.stopTest();

            Question_Answer__c saved1 = [SELECT Answer__c, Is_Answered__c FROM Question_Answer__c WHERE Id = :q1.Id];
            Question_Answer__c untouchedOther = [SELECT Answer__c, Is_Answered__c FROM Question_Answer__c WHERE Id = :qOther.Id];
            System.assertEquals('My valid answer', saved1.Answer__c);
            System.assertEquals(true, saved1.Is_Answered__c);
            System.assertEquals(null, untouchedOther.Answer__c, 'Other candidate record must not be modified');
            System.assertEquals('Submitted', [SELECT Test_Status__c FROM Candidate__c WHERE Id = :cand1.Id].Test_Status__c);
        }
    }

    @IsTest
    static void getComponentNamespace_returnsPackageNamespaceOrDefault() {
        String ns = new ExamPlatformController().getComponentNamespace();
        System.assert(String.isNotBlank(ns));
    }
}