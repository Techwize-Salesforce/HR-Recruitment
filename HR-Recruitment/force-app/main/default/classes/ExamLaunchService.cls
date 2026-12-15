public without sharing class ExamLaunchService
{
    private static final String STATUS_NOT_STARTED = 'Not Started';
    private static final String STATUS_SUBMITTED   = 'Submitted';
    private static final Integer DEFAULT_DURATION_MINUTES = 30;

    @AuraEnabled
    public static Boolean verifyCode(String email, String verificationCode)
    {
        getVerifiedCandidate(email, verificationCode); // throws if anything is wrong
        return true;
    }

    @AuraEnabled
    public static ExamWrapper getExamDetails(String email, String verificationCode)
    {
        Candidate__c candidate = getVerifiedCandidate(email, verificationCode);

        List<Question_Answer__c> qAns = [SELECT Id, Question__c FROM Question_Answer__c WHERE Candidate__c = :candidate.Id ORDER BY Name];

        if (qAns.isEmpty())
        {
            throw fail('Exam questions are not ready yet. Please contact the recruiter.');
        }

        // Duration: JD override -> Technology default -> fallback
        Decimal minutes = candidate.Job_Description__r?.Exam_Duration_In_Minutes__c;
        if (minutes == null || minutes <= 0)
        {
            minutes = candidate.Job_Description__r?.Technology__r?.Duration__c;
        }
        if (minutes == null || minutes <= 0)
        {
            minutes = DEFAULT_DURATION_MINUTES;
        }

        ExamWrapper wrapper = new ExamWrapper();
        wrapper.technologyName  = candidate.Job_Description__r?.Technology__r?.Name;
        wrapper.durationMinutes = minutes.intValue();
        wrapper.questions       = new List<QuestionWrapper>();

        for (Question_Answer__c qa : qAns)
        {
            QuestionWrapper q = new QuestionWrapper();
            q.id       = qa.Id;
            q.question = qa.Question__c;
            wrapper.questions.add(q);
        }
        return wrapper;
    }
    @AuraEnabled
    public static void submitExam(String email, String verificationCode, String answersJson)
    {
        Candidate__c candidate = getVerifiedCandidate(email, verificationCode);

        List<AnswerWrapper> answers;
        try
        {
            answers = (List<AnswerWrapper>) JSON.deserialize(answersJson, List<AnswerWrapper>.class);
        }
        catch (Exception e)
        {
            throw fail('Invalid answers submitted.');
        }

        // Only allow updates to questions that belong to this candidate
        Map<Id, Question_Answer__c> ownedQuestions = new Map<Id, Question_Answer__c>([SELECT Id FROM Question_Answer__c WHERE Candidate__c = :candidate.Id]);

        List<Question_Answer__c> toUpdate = new List<Question_Answer__c>();
        for (AnswerWrapper a : answers)
        {
            if (a.id == null || !ownedQuestions.containsKey(a.id))
            {
                continue;
            }
            toUpdate.add(new Question_Answer__c(
                Id             = a.id,
                Answer__c      = a.answer,
                Is_Answered__c = String.isNotBlank(a.answer)
            ));
        }

        try
        {
            if (!toUpdate.isEmpty())
            {
                update toUpdate;
            }
            update new Candidate__c(Id = candidate.Id, Test_Status__c = STATUS_SUBMITTED);
        }
        catch (DmlException e)
        {
            throw fail('Could not save your answers: ' + e.getDmlMessage(0));
        }
    }

    private static Candidate__c getVerifiedCandidate(String email, String verificationCode)
    {
        if (String.isBlank(email) || String.isBlank(verificationCode))
        {
            throw fail('Email and verification code are required.');
        }

        List<Candidate__c> candidates = [SELECT Id, Verification_Code__c, Test_Status__c, Job_Description__r.Exam_Duration_In_Minutes__c,
                   Job_Description__r.Technology__r.Name, Job_Description__r.Technology__r.Duration__c
            FROM Candidate__c WHERE Candidate_Email__c = :email.trim() LIMIT 1];

        if (candidates.isEmpty() || String.isBlank(candidates[0].Verification_Code__c) || candidates[0].Verification_Code__c != verificationCode.trim())
        {
            throw fail('Invalid email or verification code.');
        }

        Candidate__c candidate = candidates[0];
        if (String.isNotBlank(candidate.Test_Status__c) && candidate.Test_Status__c != STATUS_NOT_STARTED)
        {
            throw fail('You have already attempted this exam.');
        }
        return candidate;
    }

    private static AuraHandledException fail(String message)
    {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }
    
    public class ExamWrapper
    {
        @AuraEnabled public String technologyName;
        @AuraEnabled public Integer durationMinutes;
        @AuraEnabled public List<QuestionWrapper> questions;
    }

    public class QuestionWrapper
    {
        @AuraEnabled public Id id;
        @AuraEnabled public String question;
    }

    public class AnswerWrapper
    {
        public Id id;
        public String answer;
    }
}