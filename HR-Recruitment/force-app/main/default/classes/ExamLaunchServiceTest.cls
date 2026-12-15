@IsTest
private class ExamLaunchServiceTest
{
    private static final String EMAIL = 'candidate@example.com';
    private static final String CODE  = 'CODE1234';
    private static final String STATUS_NOT_STARTED = 'Not Started';
    private static final String STATUS_SUBMITTED   = 'Submitted';
    private static final Integer QUESTION_COUNT    = 3;

    @TestSetup
    static void setup()
    {
        Technology__c t = new Technology__c();
        t.Name = 'Senior Salesforce Developer';
        t.Techwize_HR360__Duration__c = 10;
        t.Techwize_HR360__Number_Of_Questions__c = 5;
        insert t;

        Contact c = new Contact();
        c.LastName = 'Patel';
        c.FirstName = 'Shashikant';
        insert c;

        Job_Description__c j = new Job_Description__c();
        j.Name = 'Senior Salesforce Developer';
        j.Techwize_HR360__Technology__c = t.Id;
        j.Techwize_HR360__Mandatory_Skills__c = 'Advanced Apex programming, design patterns';
        j.Techwize_HR360__Min_Experience__c = 6;
        j.Techwize_HR360__Education__c = 'BTech / BE in IT related fields';
        j.Techwize_HR360__Recruiter_Name__c = c.Id;
        insert j;

        Candidate__c canRec = createCandidate(j.Id, EMAIL, CODE, STATUS_NOT_STARTED, QUESTION_COUNT);
        Techwize_HR360__Question_Answer__c qa = new Techwize_HR360__Question_Answer__c();
        qa.Techwize_HR360__Question__c = 'How have you utilized Lightning Web Components in your previous roles?';
        qa.Techwize_HR360__Answer__c = 'Testing...';
        qa.Techwize_HR360__Candidate__c = canRec.Id;
        insert qa;
    }

    private static Candidate__c createCandidate(Id jobId, String email, String code, String status, Integer questionCount)
    {
        Candidate__c candidate = new Candidate__c(
            Candidate_Email__c   = email,
            Verification_Code__c = code,
            Test_Status__c       = status,
            Job_Description__c   = jobId
        );
        insert candidate;

        List<Question_Answer__c> questions = new List<Question_Answer__c>();
        for (Integer i = 0; i < questionCount; i++)
        {
            questions.add(new Question_Answer__c(Candidate__c = candidate.Id, Question__c = 'Question ' + (i + 1)));
        }
        if (!questions.isEmpty())
        {
            insert questions;
        }
        return candidate;
    }

    private static Candidate__c getMainCandidate()
    {
        return [SELECT Id, Job_Description__c FROM Candidate__c WHERE Candidate_Email__c = :EMAIL LIMIT 1];
    }

    private static List<Question_Answer__c> getQuestions(Id candidateId)
    {
        return [SELECT Id FROM Question_Answer__c WHERE Candidate__c = :candidateId ORDER BY Name];
    }

    private static void callVerify(String email, String code)
    {
        try
        {
            ExamLaunchService.verifyCode(email, code);
        }
        catch (AuraHandledException e)
        {
        }
    }

    private static void callDetails(String email, String code)
    {
        try
        {
            ExamLaunchService.getExamDetails(email, code);
        }
        catch (AuraHandledException e)
        {
        }
    }

    private static void callSubmit(String email, String code, String json)
    {
        try
        {
            ExamLaunchService.submitExam(email, code, json);
        }
        catch (AuraHandledException e)
        {
        }
    }

    @IsTest
    static void verifyCode_valid()
    {
        Test.startTest();
        ExamLaunchService.verifyCode(EMAIL, CODE);
        Test.stopTest();
    }

    @IsTest
    static void verifyCode_blankInputs()
    {
        Test.startTest();
        callVerify('', CODE);
        callVerify(EMAIL, null);
        Test.stopTest();
    }

    @IsTest
    static void verifyCode_invalid()
    {
        Test.startTest();
        callVerify(EMAIL, 'WRONG');
        Test.stopTest();
    }

    @IsTest
    static void verifyCode_alreadyAttempted()
    {
        Candidate__c candidate = getMainCandidate();
        candidate.Test_Status__c = STATUS_SUBMITTED;
        update candidate;

        Test.startTest();
        callVerify(EMAIL, CODE);
        Test.stopTest();
    }

    @IsTest
    static void getExamDetails_technologyDuration()
    {
        Test.startTest();
        ExamLaunchService.getExamDetails(EMAIL, CODE);
        Test.stopTest();
    }

    @IsTest
    static void getExamDetails_jobDuration()
    {
        Candidate__c candidate = getMainCandidate();
        update new Job_Description__c(Id = candidate.Job_Description__c, Exam_Duration_In_Minutes__c = 20);

        Test.startTest();
        ExamLaunchService.getExamDetails(EMAIL, CODE);
        Test.stopTest();
    }

    @IsTest
    static void getExamDetails_defaultDuration()
    {
        Technology__c tech = [SELECT Id FROM Technology__c LIMIT 1];
        update new Technology__c(Id = tech.Id, Techwize_HR360__Duration__c = 5);

        Test.startTest();
        ExamLaunchService.getExamDetails(EMAIL, CODE);
        Test.stopTest();
    }

    @IsTest
    static void getExamDetails_noQuestions()
    {
        Job_Description__c job = [SELECT Id FROM Job_Description__c LIMIT 1];
        createCandidate(job.Id, 'empty@example.com', 'EMPTY1', STATUS_NOT_STARTED, 0);

        Test.startTest();
        callDetails('empty@example.com', 'EMPTY1');
        Test.stopTest();
    }

    @IsTest
    static void submitExam_valid()
    {
        List<Question_Answer__c> q = getQuestions(getMainCandidate().Id);
        String json = '[{"id":"' + q[0].Id + '","answer":"Answer 1"},'
                    + '{"id":"' + q[1].Id + '","answer":"   "},'
                    + '{"id":"' + q[2].Id + '","answer":"Answer 3"}]';

        Test.startTest();
        ExamLaunchService.submitExam(EMAIL, CODE, json);
        Test.stopTest();
    }

    @IsTest
    static void submitExam_emptyList()
    {
        Test.startTest();
        ExamLaunchService.submitExam(EMAIL, CODE, '[]');
        Test.stopTest();
    }

    /*@IsTest
    static void submitExam_ignoresInvalidEntries()
    {
        List<Question_Answer__c> q = getQuestions(getMainCandidate().Id);
        Job_Description__c job = [SELECT Id FROM Job_Description__c LIMIT 1];
        Candidate__c other = createCandidate(job.Id, 'other@example.com', 'OTHER1', STATUS_NOT_STARTED, 1);
        Question_Answer__c foreign = getQuestions(other.Id)[0];

        String json = '[{"id":"' + q[0].Id + '","answer":"First"},'
                    + '{"id":"' + q[0].Id + '","answer":"Duplicate"},'
                    + 'null,'
                    + '{"id":"' + foreign.Id + '","answer":"Other"}]';

        Test.startTest();
        ExamLaunchService.submitExam(EMAIL, CODE, json);
        Test.stopTest();
    }*/

    @IsTest
    static void submitExam_invalidJson()
    {
        Test.startTest();
        callSubmit(EMAIL, CODE, '{not valid json');
        callSubmit(EMAIL, CODE, 'null');
        Test.stopTest();
    }

    @IsTest
    static void submitExam_tooManyAnswers()
    {
        List<Question_Answer__c> q = getQuestions(getMainCandidate().Id);
        String entry = '{"id":"' + q[0].Id + '","answer":"x"}';
        String json = '[' + entry + ',' + entry + ',' + entry + ',' + entry + ']';

        Test.startTest();
        callSubmit(EMAIL, CODE, json);
        Test.stopTest();
    }

    @IsTest
    static void submitExam_alreadySubmitted()
    {
        ExamLaunchService.submitExam(EMAIL, CODE, '[]');

        Test.startTest();
        callSubmit(EMAIL, CODE, '[]');
        Test.stopTest();
    }
}