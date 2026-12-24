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

    private class StagedSchedule {
        Integer resultIndex;
        Candidate__c cand;
        Candidate__c updateRecord;
        String examLink;
        Datetime expiryTime;
        String code;
        String recruiterEmail;
    }

    @InvocableMethod(
        label='Schedule Candidate Exam and Send Email'
        description='Saves scheduled exam time and expiry time on Candidate__c and emails the configured site link.'
    )
    public static List<ScheduleResult> scheduleExam(List<ScheduleRequest> requests) {
        List<ScheduleResult> results = new List<ScheduleResult>();
        if (requests == null || requests.isEmpty()) {
            return results;
        }

        for (Integer i = 0; i < requests.size(); i++) {
            ScheduleResult res = new ScheduleResult();
            res.success = false;
            results.add(res);
        }

        Exam_Site_Config__c siteCfg = Exam_Site_Config__c.getOrgDefaults();
        if (siteCfg == null || siteCfg.Is_Configured__c != true || String.isBlank(siteCfg.Final_Exam_URL__c)) {
            for (ScheduleResult res : results) {
                res.message = 'No exam site is configured. Please configure the Exam Site in the HR360 Setup tab before scheduling an exam.';
            }
            return results;
        }

        Set<Id> candidateIds = new Set<Id>();
        for (ScheduleRequest req : requests) {
            if (req != null && req.candidateId != null && req.scheduledDateTime != null) {
                candidateIds.add(req.candidateId);
            }
        }

        Map<Id, Candidate__c> candidateMap = candidateIds.isEmpty()
            ? new Map<Id, Candidate__c>()
            : new Map<Id, Candidate__c>([
                SELECT Id, Name, Candidate_Email__c, Test_Status__c, Verification_Code__c,
                       Job_Description__r.Exam_Duration_In_Minutes__c,
                       Job_Description__r.Technology__r.Duration__c,
                       Job_Description__r.Recruiter_Name__r.Email
                FROM Candidate__c
                WHERE Id IN :candidateIds
                WITH USER_MODE
            ]);

        List<OrgWideEmailAddress> oweas = [
            SELECT Id FROM OrgWideEmailAddress WITH SYSTEM_MODE LIMIT 1
        ];
        Id oweaId = oweas.isEmpty() ? null : oweas[0].Id;

        Map<Id, StagedSchedule> stagedByCandidateId = new Map<Id, StagedSchedule>();
        Map<Id, List<Integer>> duplicateResultIndices = new Map<Id, List<Integer>>();

        for (Integer i = 0; i < requests.size(); i++) {
            ScheduleRequest req = requests[i];
            ScheduleResult res = results[i];

            if (req == null || req.candidateId == null || req.scheduledDateTime == null) {
                res.message = 'Candidate Id and Scheduled Exam Date & Time are required.';
                continue;
            }

            Candidate__c cand = candidateMap.get(req.candidateId);
            if (cand == null) {
                res.message = 'Candidate record not found.';
                continue;
            }
            if (String.isBlank(cand.Candidate_Email__c)) {
                res.message = 'Candidate email address is missing on this record.';
                continue;
            }
            if (cand.Test_Status__c == 'Submitted' || cand.Test_Status__c == 'Evaluated') {
                res.message = 'This candidate has already completed the exam.';
                continue;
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

            Candidate__c updateRec = new Candidate__c(
                Id = cand.Id,
                Scheduled_Exam_Time__c = req.scheduledDateTime,
                Link_Expiry_Time__c = expiryTime,
                Verification_Code__c = code
            );

            StagedSchedule staged = new StagedSchedule();
            staged.resultIndex = i;
            staged.cand = cand;
            staged.updateRecord = updateRec;
            staged.examLink = buildCandidateExamUrl(siteCfg.Final_Exam_URL__c, cand.Candidate_Email__c);
            staged.expiryTime = expiryTime;
            staged.code = code;
            staged.recruiterEmail = (cand.Job_Description__r != null && cand.Job_Description__r.Recruiter_Name__r != null)
                ? cand.Job_Description__r.Recruiter_Name__r.Email
                : null;

            stagedByCandidateId.put(cand.Id, staged);
            if (!duplicateResultIndices.containsKey(cand.Id)) {
                duplicateResultIndices.put(cand.Id, new List<Integer>());
            }
            duplicateResultIndices.get(cand.Id).add(i);
        }

        if (stagedByCandidateId.isEmpty()) {
            return results;
        }

        List<StagedSchedule> stagedList = stagedByCandidateId.values();
        List<Candidate__c> updates = new List<Candidate__c>();
        for (StagedSchedule item : stagedList) {
            updates.add(item.updateRecord);
        }

        List<Error_Log__c> errorLogs = new List<Error_Log__c>();
        List<Messaging.SingleEmailMessage> emailsToSend = new List<Messaging.SingleEmailMessage>();
        List<StagedSchedule> emailedItems = new List<StagedSchedule>();

        Database.SaveResult[] saveResults = Database.update(updates, false, AccessLevel.USER_MODE);
        for (Integer j = 0; j < saveResults.size(); j++) {
            StagedSchedule item = stagedList[j];
            Database.SaveResult sr = saveResults[j];
            if (sr.isSuccess()) {
                emailsToSend.add(buildScheduledEmail(
                    item.cand.Candidate_Email__c,
                    item.recruiterEmail,
                    item.examLink,
                    item.code,
                    item.updateRecord.Scheduled_Exam_Time__c,
                    item.expiryTime,
                    oweaId
                ));
                emailedItems.add(item);
            } else {
                String dmlMsg = sr.getErrors().isEmpty()
                    ? 'Failed to update candidate schedule.'
                    : sr.getErrors()[0].getMessage();
                for (Integer resIdx : duplicateResultIndices.get(item.cand.Id)) {
                    results[resIdx].success = false;
                    results[resIdx].message = dmlMsg;
                }
                errorLogs.add(ErrorLogService.buildMessageLog(
                    'ScheduleCandidateExamAction', 'scheduleExam', 'DmlException', dmlMsg, String.valueOf(item.cand.Id), 'Apex'
                ));
            }
        }

        if (!emailsToSend.isEmpty()) {
            try {
                Messaging.SendEmailResult[] emailResults = Messaging.sendEmail(emailsToSend, false);
                for (Integer j = 0; j < emailResults.size(); j++) {
                    StagedSchedule item = emailedItems[j];
                    Messaging.SendEmailResult er = emailResults[j];
                    Boolean ok = er.isSuccess();
                    String msg = ok
                        ? 'Exam scheduled and invitation email sent to ' + item.cand.Candidate_Email__c + '.'
                        : 'Exam schedule saved, but failed to send email: ' + (er.getErrors().isEmpty() ? 'Unknown error.' : er.getErrors()[0].getMessage());

                    for (Integer resIdx : duplicateResultIndices.get(item.cand.Id)) {
                        results[resIdx].success = ok;
                        results[resIdx].examLink = item.examLink;
                        results[resIdx].expiryTime = item.expiryTime;
                        results[resIdx].message = msg;
                    }
                    if (!ok) {
                        errorLogs.add(ErrorLogService.buildMessageLog(
                            'ScheduleCandidateExamAction', 'scheduleExam', 'EmailException', msg, String.valueOf(item.cand.Id), 'Apex'
                        ));
                    }
                }
            } catch (Exception e) {
                for (StagedSchedule item : emailedItems) {
                    for (Integer resIdx : duplicateResultIndices.get(item.cand.Id)) {
                        results[resIdx].success = false;
                        results[resIdx].examLink = item.examLink;
                        results[resIdx].expiryTime = item.expiryTime;
                        results[resIdx].message = 'Exam schedule saved, but failed to send email: ' + e.getMessage();
                    }
                    Error_Log__c logEntry = ErrorLogService.buildLog(
                        'ScheduleCandidateExamAction', 'scheduleExam', e, String.valueOf(item.cand.Id), 'Apex'
                    );
                    if (logEntry != null) {
                        errorLogs.add(logEntry);
                    }
                }
            }
        }

        if (!errorLogs.isEmpty()) {
            ErrorLogService.logBatch(errorLogs);
        }

        return results;
    }

    @TestVisible
    private static String buildCandidateExamUrl(String baseFinalUrl, String candidateEmail) {
        if (String.isBlank(baseFinalUrl)) {
            return null;
        }
        String separator = baseFinalUrl.contains('?') ? '&' : '?';
        return baseFinalUrl + separator + 'email=' + EncodingUtil.urlEncode(candidateEmail, 'UTF-8');
    }

    private static Messaging.SingleEmailMessage buildScheduledEmail(
        String canEmail,
        String recEmail,
        String examLink,
        String code,
        Datetime scheduledTime,
        Datetime expiryTime,
        Id oweaId
    ) {
        Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
        mail.setToAddresses(new String[] { canEmail });
        if (String.isNotBlank(recEmail)) {
            mail.setCCAddresses(new String[] { recEmail });
        }
        if (oweaId != null) {
            mail.setOrgWideEmailAddressId(oweaId);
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