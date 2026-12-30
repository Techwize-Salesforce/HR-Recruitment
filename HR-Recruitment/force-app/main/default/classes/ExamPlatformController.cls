/**
 * ExamPlatformController
 * Dedicated guest-accessible controller for the public examPlatform LWC.
 * Runs without sharing because unauthenticated Site Guest Users do not own
 * Candidate__c or Question_Answer__c records; all access is gated server-side
 * by matching Candidate_Email__c, Verification_Code__c, and Test_Status__c.
 */
public without sharing class ExamPlatformController {

    private static final String MSG_INVALID_VERIFICATION = 'Invalid email or verification code. Please check and try again.';
    private static final String MSG_ALREADY_ATTEMPTED = 'You have already attempted this exam before.';
    private static final String MSG_LINK_EXPIRED = 'Your exam link has expired. Please contact the recruiter.';
    private static final String MSG_UNEXPECTED = 'Something unexpected has happened. Please contact your recruiter.';

    /**
     * Returns the package namespace (or 'c' in unpackaged orgs) so Visualforce
     * Lightning Out resolves ExamPlatformApp and examPlatform in subscriber orgs.
     */
    public String getComponentNamespace() {
        String fullName = ExamPlatformController.class.getName();
        return fullName.contains('.') ? fullName.substringBefore('.') : 'c';
    }

    private static AuraHandledException buildAuraException(String message) {
        AuraHandledException ex = new AuraHandledException(message);
        ex.setMessage(message);
        return ex;
    }

    /**
     * Checks whether an email belongs to an eligible candidate without
     * ever returning the verification code to the client.
     */
    @AuraEnabled
    public static VerificationCheckResult checkCandidateEligibility(String email) {
        VerificationCheckResult res = new VerificationCheckResult();
        if (String.isBlank(email) || !email.contains('@')) {
            res.isEligible = false;
            res.message = 'Please enter a valid email address.';
            return res;
        }

        String normalizedEmail = email.trim();
        List<Candidate__c> candidates = [
            SELECT Id, Test_Status__c, Verification_Code__c, Scheduled_Exam_Time__c, Link_Expiry_Time__c
            FROM Candidate__c
            WHERE Candidate_Email__c = :normalizedEmail
            LIMIT 1
        ];

        if (candidates.isEmpty()) {
            res.isEligible = false;
            res.message = 'No candidate found with this email. Please contact recruiter.';
            return res;
        }

        Candidate__c cand = candidates[0];
        if (cand.Test_Status__c != 'Not Started') {
            res.isEligible = false;
            res.message = MSG_ALREADY_ATTEMPTED;
            return res;
        }
        if (cand.Scheduled_Exam_Time__c != null && System.now() < cand.Scheduled_Exam_Time__c) {
            res.isEligible = false;
            res.message = 'Your exam is scheduled for ' + cand.Scheduled_Exam_Time__c.format() + '. Please return at the scheduled time.';
            return res;
        }
        if (cand.Link_Expiry_Time__c != null && cand.Link_Expiry_Time__c < System.now()) {
            res.isEligible = false;
            res.message = MSG_LINK_EXPIRED;
            return res;
        }
        if (String.isBlank(cand.Verification_Code__c)) {
            res.isEligible = false;
            res.message = 'Verification code does not exist. Please contact HR.';
            return res;
        }

        res.isEligible = true;
        return res;
    }

    /**
     * Verifies the candidate's verification code on the server.
     */
    @AuraEnabled
    public static Boolean verifyCode(String email, String verificationCode) {
        if (String.isBlank(email) || String.isBlank(verificationCode)) {
            return false;
        }
        Candidate__c cand = findVerifiedCandidate(email.trim(), verificationCode.trim(), false);
        return cand != null;
    }

    /**
     * Loads exam questions and server-computed remaining time only after
     * verifying email + verificationCode on the server.
     */
    @AuraEnabled
    public static ExamDetailsWrapper getExamDetails(String email, String verificationCode) {
        if (String.isBlank(email) || String.isBlank(verificationCode)) {
            throw buildAuraException(MSG_INVALID_VERIFICATION);
        }

        Candidate__c candidate = findVerifiedCandidate(email.trim(), verificationCode.trim(), true);
        if (candidate == null) {
            throw buildAuraException(MSG_INVALID_VERIFICATION);
        }

        Decimal durationMinutes = (candidate.Job_Description__r != null && candidate.Job_Description__r.Exam_Duration_In_Minutes__c != null)
            ? candidate.Job_Description__r.Exam_Duration_In_Minutes__c
            : (candidate.Job_Description__r != null && candidate.Job_Description__r.Technology__r != null
                ? candidate.Job_Description__r.Technology__r.Duration__c
                : null);

        Integer totalSeconds = (durationMinutes != null) ? Integer.valueOf(durationMinutes * 60) : 0;

        Integer remainingSeconds;
        if (candidate.Exam_Start_Time__c == null) {
            candidate.Exam_Start_Time__c = System.now();
            update candidate;
            remainingSeconds = totalSeconds;
        } else {
            Long elapsedSeconds = (System.now().getTime() - candidate.Exam_Start_Time__c.getTime()) / 1000;
            Integer remaining = totalSeconds - Integer.valueOf(elapsedSeconds);
            remainingSeconds = remaining > 0 ? remaining : 0;
        }

        List<Question_Answer__c> qAns = [
            SELECT Id, Name, Question__c, Answer__c
            FROM Question_Answer__c
            WHERE Candidate__c = :candidate.Id
            ORDER BY Name
            LIMIT 500
        ];

        ExamDetailsWrapper wrapper = new ExamDetailsWrapper();
        wrapper.technologyName = (candidate.Job_Description__r != null && candidate.Job_Description__r.Technology__r != null)
            ? candidate.Job_Description__r.Technology__r.Name
            : candidate.Technology_Name__c;
        wrapper.remainingSeconds = remainingSeconds;
        wrapper.qAnDetails = new List<QuestionWrapper>();

        for (Question_Answer__c qa : qAns) {
            QuestionWrapper qWrap = new QuestionWrapper();
            qWrap.id = qa.Id;
            qWrap.question = qa.Question__c;
            qWrap.answer = qa.Answer__c;
            wrapper.qAnDetails.add(qWrap);
        }

        return wrapper;
    }

    /**
     * Submits candidate answers after re-verifying email + verificationCode
     * and validating that every Question_Answer__c Id belongs to that candidate (prevents IDOR).
     */
    @AuraEnabled
    public static void submitExamAnswers(String email, String verificationCode, String answersJson) {
        if (String.isBlank(email) || String.isBlank(verificationCode) || String.isBlank(answersJson)) {
            throw buildAuraException(MSG_INVALID_VERIFICATION);
        }

        Candidate__c candidate = findVerifiedCandidate(email.trim(), verificationCode.trim(), true);
        if (candidate == null) {
            throw buildAuraException(MSG_INVALID_VERIFICATION);
        }

        List<AnswerInput> submittedAnswers;
        try {
            submittedAnswers = (List<AnswerInput>) JSON.deserialize(answersJson, List<AnswerInput>.class);
        } catch (JSONException e) {
            ErrorLogService.log('ExamPlatformController', 'submitExamAnswers', e, candidate.Id);
            throw buildAuraException('Invalid answer payload.');
        }

        if (submittedAnswers == null || submittedAnswers.isEmpty()) {
            return;
        }

        Map<Id, Question_Answer__c> ownedQuestions = new Map<Id, Question_Answer__c>([
            SELECT Id
            FROM Question_Answer__c
            WHERE Candidate__c = :candidate.Id
            LIMIT 500
        ]);

        List<Question_Answer__c> toUpdate = new List<Question_Answer__c>();
        for (AnswerInput item : submittedAnswers) {
            if (item == null || String.isBlank(item.id)) {
                continue;
            }
            Id qaId;
            try {
                qaId = Id.valueOf(item.id);
            } catch (StringException e) {
                continue;
            }
            // Enforce ownership so a guest user cannot modify another candidate's records
            if (!ownedQuestions.containsKey(qaId)) {
                continue;
            }
            toUpdate.add(new Question_Answer__c(
                Id = qaId,
                Answer__c = item.answer,
                Is_Answered__c = String.isNotBlank(item.answer)
            ));
        }

        if (!toUpdate.isEmpty()) {
            update toUpdate;
        }

        candidate.Test_Status__c = 'Submitted';
        update candidate;

        String technologyName = (candidate.Job_Description__r != null && candidate.Job_Description__r.Technology__r != null)
            ? candidate.Job_Description__r.Technology__r.Name
            : candidate.Technology_Name__c;
        String recruiterEmail = (candidate.Job_Description__r != null && candidate.Job_Description__r.Recruiter_Name__r != null)
            ? candidate.Job_Description__r.Recruiter_Name__r.Email
            : null;

        if (String.isNotBlank(recruiterEmail)) {
            sendEmailToRecruiter(candidate, technologyName, ownedQuestions.size(), recruiterEmail);
        }

        // Publish after commit so ExamSubmissionTrigger runs as Automated Process (not Guest User)
        EventBus.publish(new Exam_Submission__e(Candidate_Id__c = String.valueOf(candidate.Id)));
    }

    private static Candidate__c findVerifiedCandidate(String email, String verificationCode, Boolean throwOnStatusError) {
        List<Candidate__c> candidates = [
            SELECT Id, Name, Candidate_Email__c, Technology_Name__c, Test_Status__c,
                   Verification_Code__c, Scheduled_Exam_Time__c, Exam_Start_Time__c, Link_Expiry_Time__c,
                   Job_Description__r.Exam_Duration_In_Minutes__c,
                   Job_Description__r.Technology__r.Name,
                   Job_Description__r.Technology__r.Duration__c,
                   Job_Description__r.Recruiter_Name__r.Email
            FROM Candidate__c
            WHERE Candidate_Email__c = :email
            LIMIT 1
        ];

        if (candidates.isEmpty()) {
            return null;
        }

        Candidate__c cand = candidates[0];
        if (cand.Test_Status__c != 'Not Started') {
            if (throwOnStatusError) {
                throw buildAuraException(MSG_ALREADY_ATTEMPTED);
            }
            return null;
        }
        if (cand.Scheduled_Exam_Time__c != null && System.now() < cand.Scheduled_Exam_Time__c) {
            if (throwOnStatusError) {
                throw buildAuraException('Your exam is scheduled for ' + cand.Scheduled_Exam_Time__c.format() + '. Please return at the scheduled time.');
            }
            return null;
        }
        if (cand.Link_Expiry_Time__c != null && cand.Link_Expiry_Time__c < System.now()) {
            if (throwOnStatusError) {
                throw buildAuraException(MSG_LINK_EXPIRED);
            }
            return null;
        }
        if (String.isBlank(cand.Verification_Code__c) || !cand.Verification_Code__c.equals(verificationCode)) {
            return null;
        }
        return cand;
    }

    private static void sendEmailToRecruiter(Candidate__c candidate, String technology, Integer totalQuestions, String recruiterEmail) {
        try {
            String safeName = String.isNotBlank(candidate.Name) ? candidate.Name.escapeHtml4() : 'Candidate';
            String safeEmail = String.isNotBlank(candidate.Candidate_Email__c) ? candidate.Candidate_Email__c.escapeHtml4() : 'N/A';
            String safeTech = String.isNotBlank(technology) ? technology.escapeHtml4() : 'N/A';

            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new String[] { recruiterEmail });
            mail.setSubject('Exam Submitted - ' + candidate.Name + (String.isNotBlank(technology) ? ' (' + technology + ')' : ''));

            String emailBody = '<html><body style="font-family: Arial, sans-serif; color: #333;">'
                + '<div style="max-width: 700px; margin: 0 auto; padding: 20px; border: 1px solid #ddd; border-radius: 8px;">'
                + '<h2 style="color: #0070d2; border-bottom: 2px solid #0070d2; padding-bottom: 10px;">Exam Submission Notification</h2>'
                + '<div style="background-color: #f4f6f9; padding: 15px; border-radius: 5px; margin: 20px 0;">'
                + '<h3 style="margin-top: 0; color: #0070d2;">Candidate Details</h3>'
                + '<table style="width: 100%; border-collapse: collapse;">'
                + '<tr><td style="padding: 8px 0; font-weight: bold; width: 150px;">Name:</td><td>' + safeName + '</td></tr>'
                + '<tr><td style="padding: 8px 0; font-weight: bold;">Email:</td><td>' + safeEmail + '</td></tr>'
                + '<tr><td style="padding: 8px 0; font-weight: bold;">Technology:</td><td>' + safeTech + '</td></tr>'
                + '<tr><td style="padding: 8px 0; font-weight: bold;">Status:</td><td><span style="color: #2e844a; font-weight: bold;">Submitted</span></td></tr>'
                + '<tr><td style="padding: 8px 0; font-weight: bold;">Total Questions:</td><td>' + totalQuestions + '</td></tr>'
                + '</table></div>'
                + '<div style="margin-top: 30px; padding-top: 20px; border-top: 1px solid #ddd; text-align: center; color: #666;">'
                + '<p style="margin: 5px 0;">This is an automated notification from the Recruitment System.</p>'
                + '</div></div></body></html>';

            mail.setHtmlBody(emailBody);
            Messaging.sendEmail(new Messaging.SingleEmailMessage[] { mail });
        } catch (Exception e) {
            ErrorLogService.log('ExamPlatformController', 'sendEmailToRecruiter', e, candidate != null ? candidate.Id : null);
            System.debug('Error sending email: ' + e.getMessage());
        }
    }

    public class VerificationCheckResult {
        @AuraEnabled public Boolean isEligible { get; set; }
        @AuraEnabled public String message { get; set; }
    }

    public class ExamDetailsWrapper {
        @AuraEnabled public String technologyName { get; set; }
        @AuraEnabled public Integer remainingSeconds { get; set; }
        @AuraEnabled public List<QuestionWrapper> qAnDetails { get; set; }
    }

    public class QuestionWrapper {
        @AuraEnabled public String id { get; set; }
        @AuraEnabled public String question { get; set; }
        @AuraEnabled public String answer { get; set; }
    }

    public class AnswerInput {
        public String id;
        public String answer;
    }
}