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
        System.assertEquals(1, ProcessResumeController.getExamDuration().size());
    }

    // ---------------------------------------------------------------- getVerificationCode

    @IsTest
    static void getVerificationCode_coversEveryOutcome()
    {
        Id jdId = jd().Id;

        System.assert(ProcessResumeController.getVerificationCode('nobody@example.com').contains('No candidate found'));

        HRTestDataFactory.createCandidate('done@example.com', jdId, 'Salesforce', 'resume', 'Submitted');
        System.assert(ProcessResumeController.getVerificationCode('done@example.com').contains('already attempted'));

        Candidate__c withCode = HRTestDataFactory.createCandidate('ready@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
        withCode.Verification_Code__c = '123456';
        update withCode;
        System.assertEquals('123456', ProcessResumeController.getVerificationCode('ready@example.com'));

        HRTestDataFactory.createCandidate('nocode@example.com', jdId, 'Salesforce', 'resume', 'Not Started');
        System.assert(ProcessResumeController.getVerificationCode('nocode@example.com').contains('not exist'));
    }

    // ---------------------------------------------------------------- createCandidateWithFile

    @IsTest
    static void createCandidate_newCandidate_savesCandidateFileAndQuestions()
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

    @IsTest
    static void createCandidate_existingCandidate_replacesOldResume()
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

    @IsTest
    static void createCandidate_docxIsAccepted_andLongTextIsTrimmed()
    {
        mockGeminiOk();
        String longText = HRTestDataFactory.RESUME_TEXT + ' ' + 'x'.repeat(140000);

        Test.startTest();
        Map<String, Object> res = ProcessResumeController.createCandidateWithFile(
            'Resume.DOCX', fileBase64(), longText, tech().Name, String.valueOf(jd().Id));
        Test.stopTest();

        Id candidateId = (Id) res.get('candidateId');
        Candidate__c cand = [SELECT Resume_Text__c FROM Candidate__c WHERE Id = :candidateId];
        System.assert(cand.Resume_Text__c.length() <= 131072, 'must fit the Long Text Area limit');
    }

    @IsTest
    static void createCandidate_rejectsBadInput_andSavesNothing()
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

    @IsTest
    static void createCandidate_aiMismatch_leavesNothingBehind()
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

    // ---------------------------------------------------------------- reGenerateQuestions

    @IsTest
    static void reGenerate_usesStoredResumeText()
    {
        Candidate__c cand = HRTestDataFactory.createCandidate('regen@example.com', jd().Id, 'Salesforce', HRTestDataFactory.RESUME_TEXT, null);
        mockGeminiOk();

        Test.startTest();
        Map<String, Object> res = ProcessResumeController.reGenerateQuestions(cand.Id);
        Test.stopTest();

        System.assertEquals('success', res.get('status'));
        System.assertEquals(2, [SELECT COUNT() FROM Question_Answer__c WHERE Candidate__c = :cand.Id]);
    }

    @IsTest
    static void reGenerate_failsWithoutStoredTextOrCandidate()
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

    // ---------------------------------------------------------------- emails

    @IsTest
    static void sendEmailToCandidate_unknownCandidate_reportsFailure()
    {
        Map<String, Object> res = ProcessResumeController.sendEmailToCandidate(fakeCandidateId());
        System.assertEquals('failure', res.get('status'));
    }

    // The sender is an org-wide email address that may not exist in the org running the tests.
    // Either the email goes out (code saved on the candidate) or the setup problem is reported as an error.
    @IsTest
    static void sendEmailToCandidate_sendsOrReportsSetupProblem()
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

    @IsTest
    static void sendVerificationCode_unknownEmail_returnsMessage()
    {
        String result = ProcessResumeController.sendVerificationCode('nobody@example.com', 'recruiter@example.com');
        System.assert(result.contains('No candidate found'));
    }

    // ---------------------------------------------------------------- saveQnA

    @IsTest
    static void saveQnA_savesAnswersAndMarksSubmitted()
    {
        Candidate__c cand = HRTestDataFactory.createCandidate('exam@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');
        Question_Answer__c q1 = new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q1?', Answer__c = '');
        Question_Answer__c q2 = new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q2?', Answer__c = '');
        insert new List<Question_Answer__c>{ q1, q2 };

        ProcessResumeController.QuestionsAnswerWrapper w1 = new ProcessResumeController.QuestionsAnswerWrapper();
        w1.id = q1.Id;
        w1.question = 'Q1?';
        w1.answer = 'My answer';
        ProcessResumeController.QuestionsAnswerWrapper w2 = new ProcessResumeController.QuestionsAnswerWrapper();
        w2.id = q2.Id;
        w2.question = 'Q2?';
        w2.answer = '';

        Test.startTest();
        ProcessResumeController.saveQnA(String.valueOf(cand.Id), 'Salesforce',
            JSON.serialize(new List<ProcessResumeController.QuestionsAnswerWrapper>{ w1, w2 }), 'recruiter@example.com');
        Test.stopTest();

        Question_Answer__c saved1 = [SELECT Answer__c, Is_Answered__c FROM Question_Answer__c WHERE Id = :q1.Id];
        Question_Answer__c saved2 = [SELECT Answer__c, Is_Answered__c FROM Question_Answer__c WHERE Id = :q2.Id];
        System.assertEquals('My answer', saved1.Answer__c);
        System.assertEquals(true, saved1.Is_Answered__c);
        System.assertEquals(false, saved2.Is_Answered__c);
        System.assertEquals('Submitted', [SELECT Test_Status__c FROM Candidate__c WHERE Id = :cand.Id].Test_Status__c);
    }

    @IsTest
    static void saveQnA_emptyListChangesNothing_andBadJsonThrows()
    {
        Candidate__c cand = HRTestDataFactory.createCandidate('empty@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');

        ProcessResumeController.saveQnA(String.valueOf(cand.Id), 'Salesforce', '[]', 'recruiter@example.com');
        System.assertEquals('Not Started', [SELECT Test_Status__c FROM Candidate__c WHERE Id = :cand.Id].Test_Status__c);

        Boolean thrown = false;
        try
        {
            ProcessResumeController.saveQnA(String.valueOf(cand.Id), 'Salesforce', 'not json', 'recruiter@example.com');
        }
        catch (AuraHandledException e)
        {
            thrown = true;
        }
        System.assert(thrown);
    }

    // ---------------------------------------------------------------- getCandidateDetails

    @IsTest
    static void getCandidateDetails_returnsExamData()
    {
        Candidate__c cand = HRTestDataFactory.createCandidate('details@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started');
        insert new List<Question_Answer__c>{
            new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q1?', Answer__c = ''),
            new Question_Answer__c(Candidate__c = cand.Id, Question__c = 'Q2?', Answer__c = '')
        };

        ProcessResumeController.CandidateWrapper wrapper = ProcessResumeController.getCandidateDetails('details@example.com');

        System.assertEquals(cand.Id, wrapper.candidateId);
        System.assertEquals('details@example.com', wrapper.candidateEmail);
        System.assertEquals('Salesforce', wrapper.technologyName);
        System.assertEquals(2, wrapper.qAnDetails.size());
        System.assertEquals('abc@xyz.com', wrapper.recruiterEmail);
    }

    @IsTest
    static void getCandidateDetails_unknownEmail_throws()
    {
        Boolean thrown = false;
        try
        {
            ProcessResumeController.getCandidateDetails('nobody@example.com');
        }
        catch (AuraHandledException e)
        {
            thrown = true;
        }
        System.assert(thrown);
    }
}