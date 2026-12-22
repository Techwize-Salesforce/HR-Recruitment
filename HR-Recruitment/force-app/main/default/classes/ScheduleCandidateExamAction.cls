/**
 * ScheduleCandidateExamAction
 * Invocable action for the Schedule_Candidate_Exam Screen Flow.
 * Calculates Link_Expiry_Time__c = scheduledDateTime + exam duration + 1 hour,
 * updates Candidate__c, and emails the configured site link + verification code.
 */
public with sharing class ScheduleCandidateExamAction {

    public class ScheduleRequest {
        @InvocableVariable(label='Candidate Record Id' required=true)
        public Id candidateId;

        @InvocableVariable(label='Scheduled Exam Date and Time' required=true)
        public Datetime scheduledDateTime;
    }

    public class ScheduleResult {
        @InvocableVariable(label='Success')
        public Boolean success;

        @InvocableVariable(label='Message')
        public String message;

        @InvocableVariable(label='Exam Link')
        public String examLink;

        @InvocableVariable(label='Link Expiry Time')
        public Datetime expiryTime;
        
    }

    @InvocableMethod(
        label='Schedule Candidate Exam and Send Email'
        description='Saves scheduled exam time and expiry time on Candidate__c and emails the configured site link.'
    )
    public static List<ScheduleResult> scheduleExam(List<ScheduleRequest> requests) {
        List<ScheduleResult> results = new List<ScheduleResult>();
        for (ScheduleRequest req : requests) {
            results.add(processRequest(req));
        }
        return results;
    }

    private static ScheduleResult processRequest(ScheduleRequest req) {
        ScheduleResult res = new ScheduleResult();
        res.success = false;

        Exam_Site_Config__c siteCfg = Exam_Site_Config__c.getOrgDefaults();
        if (siteCfg == null || siteCfg.Is_Configured__c != true || String.isBlank(siteCfg.Final_Exam_URL__c)) {
            res.message = 'No exam site is configured. Please configure the Exam Site in the HR360 Setup tab before scheduling an exam.';
            return res;
        }

        if (req == null || req.candidateId == null || req.scheduledDateTime == null) {
            res.message = 'Candidate Id and Scheduled Exam Date & Time are required.';
            return res;
        }

        List<Candidate__c> candidates = [
            SELECT Id, Name, Candidate_Email__c, Test_Status__c, Verification_Code__c,
                   Job_Description__r.Exam_Duration_In_Minutes__c,
                   Job_Description__r.Technology__r.Duration__c,
                   Job_Description__r.Recruiter_Name__r.Email
            FROM Candidate__c 
            WHERE Id = :req.candidateId with user_mode
            LIMIT 1
        ];

        if (candidates.isEmpty()) {
            res.message = 'Candidate record not found.';
            return res;
        }

        Candidate__c cand = candidates[0];
        if (String.isBlank(cand.Candidate_Email__c)) {
            res.message = 'Candidate email address is missing on this record.';
            return res;
        }
        if (cand.Test_Status__c == 'Submitted' || cand.Test_Status__c == 'Evaluated') {
            res.message = 'This candidate has already completed the exam.';
            return res;
        }

        Decimal durationMinutes = (cand.Job_Description__r != null && cand.Job_Description__r.Exam_Duration_In_Minutes__c != null)
            ? cand.Job_Description__r.Exam_Duration_In_Minutes__c
            : (cand.Job_Description__r != null && cand.Job_Description__r.Technology__r != null
                ? cand.Job_Description__r.Technology__r.Duration__c
                : 0);
        Integer examMinutes = durationMinutes != null ? Integer.valueOf(durationMinutes) : 0;
        Datetime expiryTime = req.scheduledDateTime.addMinutes(examMinutes + 60);

        Integer randomInt = Math.abs(Crypto.getRandomInteger());
        String code = String.valueOf(Math.mod(randomInt, 1000000)).leftPad(6, '0');

        cand.Scheduled_Exam_Time__c = req.scheduledDateTime;
        cand.Link_Expiry_Time__c = expiryTime;
        cand.Verification_Code__c = code;
        
        update as user cand;

        String examLink = buildCandidateExamUrl(siteCfg.Final_Exam_URL__c, cand.Candidate_Email__c);
        String recruiterEmail = (cand.Job_Description__r != null && cand.Job_Description__r.Recruiter_Name__r != null)
            ? cand.Job_Description__r.Recruiter_Name__r.Email
            : null;

        try {
            sendScheduledEmail(cand.Candidate_Email__c, recruiterEmail, examLink, code, req.scheduledDateTime, expiryTime);
        } catch (Exception e) {
            ErrorLogService.log('ScheduleCandidateExamAction', 'processRequest', e, req.candidateId);
            res.message = 'Exam schedule saved, but failed to send email: ' + e.getMessage();
            res.examLink = examLink;
            res.expiryTime = expiryTime;
            return res;
        }

        res.success = true;
        res.examLink = examLink;
        res.expiryTime = expiryTime;
        res.message = 'Exam scheduled and invitation email sent to ' + cand.Candidate_Email__c + '.';
        return res;
    }

    @TestVisible
    private static String buildCandidateExamUrl(String baseFinalUrl, String candidateEmail) {
        if (String.isBlank(baseFinalUrl)) {
            return null;
        }
        String separator = baseFinalUrl.contains('?') ? '&' : '?';
        return baseFinalUrl + separator + 'email=' + EncodingUtil.urlEncode(candidateEmail, 'UTF-8');
    }

    private static void sendScheduledEmail(
        String canEmail,
        String recEmail,
        String examLink,
        String code,
        Datetime scheduledTime,
        Datetime expiryTime
    ) {
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new String[] { canEmail });
        if (String.isNotBlank(recEmail)) {
            mail.setCCAddresses(new String[] { recEmail });
        }

        List<OrgWideEmailAddress> oweas = [
            SELECT Id FROM OrgWideEmailAddress WITH SYSTEM_MODE  LIMIT 1
        ];
        if (!oweas.isEmpty()) {
            mail.setOrgWideEmailAddressId(oweas[0].Id);
        }

        String scheduledFormatted = scheduledTime.format();
        String expiryFormatted = expiryTime.format();

        mail.setSubject('Next Step: Your Scheduled Screening Exam');
        String htmlBody = ''
            + '<html><body style="font-family:Arial, sans-serif; color:#333;">'
            + '<p>Hello,</p>'
            + '<p>Your online screening exam has been scheduled. Please use the details below to start your exam:</p>'
            + '<p><b>Scheduled Start Time:</b> ' + scheduledFormatted.escapeHtml4() + '<br/>'
            + '<b>Link Valid Until:</b> ' + expiryFormatted.escapeHtml4() + '<br/>'
            + '<b>Verification Code:</b> ' + code.escapeHtml4() + '</p>'
            + '<p><a href="' + examLink.escapeHtml4() + '" '
            + 'style="background-color:#1a73e8; color:#fff; padding:10px 18px; text-decoration:none; border-radius:5px; display:inline-block;">'
            + 'Start Screening Exam</a></p>'
            + '<p>Best regards,<br/>HR Team</p>'
            + '</body></html>';
        mail.setHtmlBody(htmlBody);
        mail.setPlainTextBody(
            'Hello,\n\n'
            + 'Your online screening exam has been scheduled.\n\n'
            + 'Scheduled Start Time: ' + scheduledFormatted + '\n'
            + 'Link Valid Until: ' + expiryFormatted + '\n'
            + 'Verification Code: ' + code + '\n\n'
            + 'Exam Link: ' + examLink + '\n\n'
            + 'Best regards,\nHR Team'
        );
        Messaging.sendEmail(new Messaging.SingleEmailMessage[] { mail });
    }
}