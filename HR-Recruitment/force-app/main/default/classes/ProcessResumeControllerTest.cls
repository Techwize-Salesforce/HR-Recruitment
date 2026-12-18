@IsTest
private class ProcessResumeControllerTest
{
    @TestSetup
    static void setup()
    {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 10);
        Contact recruiter = HRTestDataFactory.createRecruiter('abc', 'xyz', 'abc@xyz.com');
        HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);
        HRTestDataFactory.createAiConfig('gemini', 'gemini-test', 'test-gemini-key', '');
    }

    // ---------------------------------------------------------------- helpers

    private static Technology__c tech()
    {
        return [SELECT Id, Name FROM Technology__c LIMIT 1];
    }

    private static Job_Description__c jd()
    {
        return [SELECT Id FROM Job_Description__c LIMIT 1];
    }

    private static String fileBase64()
    {
        return EncodingUtil.base64Encode(Blob.valueOf('fake resume bytes'));
    }

    private static void mockGeminiOk()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.OK_JSON));
    }

    private static Id fakeCandidateId()
    {
        return Id.valueOf(Candidate__c.SObjectType.getDescribe().getKeyPrefix() + '000000000001');
    }

    private static Boolean createThrows(String fileName, String base64, String resumeText)
    {
        try
        {
            ProcessResumeController.createCandidateWithFile(fileName, base64, resumeText, tech().Name, String.valueOf(jd().Id));
            return false;
        }
        catch (AuraHandledException e)
        {
            return true;
        }
    }

    // ---------------------------------------------------------------- simple lookups

    @IsTest
    static void lookups_returnSetupData()
    {
        System.assertEquals(1, ProcessResumeController.getTechnologyNames().size());
        System.assertEquals(1, ProcessResumeController.getJobDescriptions().size());
    }

    // ---------------------------------------------------------------- createCandidateWithFile

    @IsTest
    static void createCandidate_newCandidate_savesCandidateFileAndQuestions()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            mockGeminiOk();

            Test.startTest();
            Map<String, Object> res = ProcessResumeController.createCandidateWithFile(
                'Jane Resume.pdf', fileBase64(), HRTestDataFactory.RESUME_TEXT, tech().Name, String.valueOf(jd().Id));
            Test.stopTest();

            System.assertEquals('success', res.get('status'));
            Id candidateId = (Id) res.get('candidateId');

            Candidate__c cand = [SELECT Candidate_Email__c, Resume_File_Name__c, Resume_Text__c FROM Candidate__c WHERE Id = :candidateId];
            System.assertEquals(HRTestDataFactory.RESUME_EMAIL, cand.Candidate_Email__c);
            System.assertEquals('Jane Resume.pdf', cand.Resume_File_Name__c);
            System.assertEquals(HRTestDataFactory.RESUME_TEXT, cand.Resume_Text__c);

            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :candidateId]);

            List<ContentDocumentLink> links = [SELECT ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :candidateId];
            System.assertEquals(1, links.size());
            System.assertEquals('Jane Resume', links[0].ContentDocument.Title);
        }
    }

    @IsTest
    static void createCandidate_existingCandidate_replacesOldResume()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Candidate__c existing = HRTestDataFactory.createCandidate(HRTestDataFactory.RESUME_EMAIL, jd().Id, 'Salesforce', 'old text', null);
            Id oldDocId = HRTestDataFactory.attachFile(existing.Id, 'old.pdf');
            mockGeminiOk();

            Test.startTest();
            Map<String, Object> res = ProcessResumeController.createCandidateWithFile(
                'new.pdf', fileBase64(), HRTestDataFactory.RESUME_TEXT, tech().Name, String.valueOf(jd().Id));
            Test.stopTest();

            System.assertEquals(existing.Id, (Id) res.get('candidateId'), 'must reuse the candidate with the same email');
            System.assertEquals(1, [SELECT COUNT() FROM Candidate__c WHERE Candidate_Email__c = :HRTestDataFactory.RESUME_EMAIL]);
            System.assertEquals(0, [SELECT COUNT() FROM ContentDocument WHERE Id = :oldDocId], 'old resume must be deleted');
            System.assertEquals(1, [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :existing.Id]);

            Candidate__c refreshed = [SELECT Resume_File_Name__c, Resume_Text__c FROM Candidate__c WHERE Id = :existing.Id];
            System.assertEquals('new.pdf', refreshed.Resume_File_Name__c);
            System.assertEquals(HRTestDataFactory.RESUME_TEXT, refreshed.Resume_Text__c);
            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :existing.Id]);
        }
    }

    @IsTest
    static void createCandidate_docxIsAccepted_andLongTextIsTrimmed()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            mockGeminiOk();
            String longText = HRTestDataFactory.RESUME_TEXT + ' ' + 'x'.repeat(140000);

            Test.startTest();
            Map<String, Object> res = ProcessResumeController.createCandidateWithFile(
                'Resume.DOCX', fileBase64(), longText, tech().Name, String.valueOf(jd().Id));
            Test.stopTest();

            Id candidateId = (Id) res.get('candidateId');
            Candidate__c cand = [SELECT Resume_Text__c FROM Candidate__c WHERE Id = :candidateId];
            System.assert(cand.Resume_Text__c.length() <= Candidate__c.Resume_Text__c.getDescribe().getLength(), 'must fit the Long Text Area limit');
        }
    }

    @IsTest
    static void createCandidate_rejectsBadInput_andSavesNothing()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            System.assert(createThrows('', fileBase64(), HRTestDataFactory.RESUME_TEXT), 'blank file name');
            System.assert(createThrows('resume.pdf', '', HRTestDataFactory.RESUME_TEXT), 'blank file content');
            System.assert(createThrows('resume.pdf', fileBase64(), 'too short'), 'resume text under 30 characters');
            System.assert(createThrows('resume.pdf', fileBase64(), null), 'no resume text');
            System.assert(createThrows('resume.txt', fileBase64(), HRTestDataFactory.RESUME_TEXT), 'unsupported extension');
            System.assert(createThrows('resume', fileBase64(), HRTestDataFactory.RESUME_TEXT), 'no extension');

            System.assertEquals(0, [SELECT COUNT() FROM Candidate__c]);
            System.assertEquals(0, [SELECT COUNT() FROM ContentVersion]);
        }
    }

    @IsTest
    static void createCandidate_aiMismatch_leavesNothingBehind()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.NO_MATCH_JSON));

            Test.startTest();
            Boolean thrown = createThrows('Jane Resume.pdf', fileBase64(), HRTestDataFactory.RESUME_TEXT);
            Test.stopTest();

            System.assert(thrown);
            System.assertEquals(0, [SELECT COUNT() FROM Candidate__c], 'no candidate when questions cannot be generated');
            System.assertEquals(0, [SELECT COUNT() FROM ContentVersion], 'file is only saved after the LLM call succeeds');
            System.assertEquals(0, [SELECT COUNT() FROM Question_Answer__c]);
        }
    }

    // ---------------------------------------------------------------- reGenerateQuestions

    @IsTest
    static void reGenerate_usesStoredResumeText_andReplacesUnanswered()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Candidate__c cand = HRTestDataFactory.createCandidate('regen@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started');
            Question_Answer__c oldQa = new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Old Q?', Answer__c = '');
            insert oldQa;
            mockGeminiOk();

            Test.startTest();
            Map<String, Object> res = ProcessResumeController.reGenerateQuestions(cand.Id);
            Test.stopTest();

            System.assertEquals('success', res.get('status'));
            System.assertEquals(0, [SELECT COUNT() FROM Question_Answer__c WHERE Id = :oldQa.Id], 'old unanswered question must be deleted');
            System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :cand.Id]);
        }
    }

    @IsTest
    static void reGenerate_blocksWhenSubmittedStartedOrAnswered()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Candidate__c submitted = HRTestDataFactory.createCandidate('sub@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Submitted');
            Boolean threwSubmitted = false;
            try {
                ProcessResumeController.reGenerateQuestions(submitted.Id);
            } catch (AuraHandledException e) {
                threwSubmitted = true;
            }
            System.assert(threwSubmitted, 'must block when exam already submitted');

            Candidate__c started = HRTestDataFactory.createCandidate('started@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started');
            started.Exam_Start_Time__c = System.now();
            update started;
            Boolean threwStarted = false;
            try {
                ProcessResumeController.reGenerateQuestions(started.Id);
            } catch (AuraHandledException e) {
                threwStarted = true;
            }
            System.assert(threwStarted, 'must block when exam already started');

            Candidate__c answered = HRTestDataFactory.createCandidate('ans@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, 'Not Started');
            insert new Question_Answer__c(Candidate__c = answered.Id, Question__c = 'Q1?', Answer__c = 'My answer', Is_Answered__c = true);
            Boolean threwAnswered = false;
            try {
                ProcessResumeController.reGenerateQuestions(answered.Id);
            } catch (AuraHandledException e) {
                threwAnswered = true;
            }
            System.assert(threwAnswered, 'must block when a question is already answered');
        }
    }

    @IsTest
    static void reGenerate_failsWithoutStoredTextOrCandidate()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Candidate__c noText = HRTestDataFactory.createCandidate('notext@example.com', jd().Id, 'Salesforce', null, null);

            Boolean thrownNoText = false;
            try
            {
                ProcessResumeController.reGenerateQuestions(noText.Id);
            }
            catch (AuraHandledException e)
            {
                thrownNoText = true;
            }
            System.assert(thrownNoText, 'candidate without stored resume text');

            Boolean thrownUnknown = false;
            try
            {
                ProcessResumeController.reGenerateQuestions(fakeCandidateId());
            }
            catch (AuraHandledException e)
            {
                thrownUnknown = true;
            }
            System.assert(thrownUnknown, 'candidate that does not exist');
        }
    }

    // ---------------------------------------------------------------- emails

    @IsTest
    static void sendEmailToCandidate_unknownCandidate_reportsFailure()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Map<String, Object> res = ProcessResumeController.sendEmailToCandidate(fakeCandidateId());
            System.assertEquals('failure', res.get('status'));
        }
    }

    // The sender is an org-wide email address that may not exist in the org running the tests.
    // Either the email goes out (code saved on the candidate) or the setup problem is reported as an error.
    @IsTest
    static void sendEmailToCandidate_sendsOrReportsSetupProblem()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            Candidate__c cand = HRTestDataFactory.createCandidate('mail@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');

            Boolean setupProblem = false;
            Map<String, Object> res;
            try
            {
                res = ProcessResumeController.sendEmailToCandidate(cand.Id);
            }
            catch (AuraHandledException e)
            {
                setupProblem = true;
            }

            if (!setupProblem)
            {
                System.assertEquals('success', res.get('status'));
                System.assertNotEquals(null, [SELECT Verification_Code__c FROM Candidate__c WHERE Id = :cand.Id].Verification_Code__c);
            }
        }
    }

    @IsTest
    static void sendVerificationCode_unknownEmail_returnsMessage()
    {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            String result = ProcessResumeController.sendVerificationCode('nobody@example.com', 'recruiter@example.com');
            System.assert(result.contains('No candidate found'));
        }
    }
}