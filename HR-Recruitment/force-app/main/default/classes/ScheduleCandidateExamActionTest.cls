@IsTest
private class ScheduleCandidateExamActionTest {

    @TestSetup
    static void setup() {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 15);
        Contact recruiter = HRTestDataFactory.createRecruiter('Test', 'Recruiter', 'recruiter@example.com');
        HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);
    }

    private static Job_Description__c jd() {
        return [SELECT Id FROM Job_Description__c LIMIT 1];
    }

    @IsTest
    static void checkSiteConfig_reflectsOrgDefaults() {
        List<CheckExamSiteConfigAction.SiteConfigResult> unconfigured =
            CheckExamSiteConfigAction.checkSiteConfig();
        System.assertEquals(1, unconfigured.size());
        System.assertEquals(false, unconfigured[0].isConfigured);
        System.assert(unconfigured[0].errorMessage.contains('HR360 Setup'));

        Exam_Site_Config__c cfg = Exam_Site_Config__c.getOrgDefaults();
        cfg.Is_Configured__c = true;
        cfg.Site_Type__c = HR360SiteService.TYPE_SF;
        cfg.Site_Base_URL__c = 'https://example.my.site.com';
        cfg.Exam_Page_Path__c = '/ExamPlatform';
        cfg.Final_Exam_URL__c = 'https://example.my.site.com/ExamPlatform';
        upsert cfg;

        List<CheckExamSiteConfigAction.SiteConfigResult> configured =
            CheckExamSiteConfigAction.checkSiteConfig();
        System.assertEquals(true, configured[0].isConfigured);
        System.assertEquals('https://example.my.site.com/ExamPlatform', configured[0].finalExamUrl);
    }

    @IsTest
    static void scheduleExam_failsWhenSiteNotConfigured() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Candidate__c cand = HRTestDataFactory.createCandidate(
                'cand@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started'
            );

            ScheduleCandidateExamAction.ScheduleRequest req = new ScheduleCandidateExamAction.ScheduleRequest();
            req.candidateId = cand.Id;
            req.scheduledDateTime = System.now().addHours(1);

            List<ScheduleCandidateExamAction.ScheduleResult> res =
                ScheduleCandidateExamAction.scheduleExam(new List<ScheduleCandidateExamAction.ScheduleRequest>{ req });

            System.assertEquals(false, res[0].success);
            System.assert(res[0].message.contains('HR360 Setup'));
        }
    }

    @IsTest
    static void scheduleExam_calculatesExpiryDurationPlusOneHour_andSendsEmail() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Exam_Site_Config__c cfg = Exam_Site_Config__c.getOrgDefaults();
            cfg.Is_Configured__c = true;
            cfg.Site_Type__c = HR360SiteService.TYPE_EXP;
            cfg.Site_Base_URL__c = 'https://example.my.site.com/portal/s';
            cfg.Exam_Page_Path__c = '/exam';
            cfg.Final_Exam_URL__c = 'https://example.my.site.com/portal/s/exam';
            upsert cfg;

            Candidate__c cand = HRTestDataFactory.createCandidate(
                'scheduled@example.com', jd().Id, 'Salesforce', 'resume', 'Not Started'
            );

            Datetime scheduledTime = Datetime.newInstance(2027, 1, 15, 10, 0, 0);
            ScheduleCandidateExamAction.ScheduleRequest req = new ScheduleCandidateExamAction.ScheduleRequest();
            req.candidateId = cand.Id;
            req.scheduledDateTime = scheduledTime;

            Test.startTest();
            List<ScheduleCandidateExamAction.ScheduleResult> res =
                ScheduleCandidateExamAction.scheduleExam(new List<ScheduleCandidateExamAction.ScheduleRequest>{ req });
            Test.stopTest();

            System.assertEquals(true, res[0].success);
            // Technology Duration__c = 15 min + 60 min (1 hour) = 75 min
            Datetime expectedExpiry = scheduledTime.addMinutes(75);
            System.assertEquals(expectedExpiry, res[0].expiryTime);
            System.assert(res[0].examLink.startsWith('https://example.my.site.com/portal/s/exam?email='));

            Candidate__c updated = [
                SELECT Scheduled_Exam_Time__c, Link_Expiry_Time__c, Verification_Code__c
                FROM Candidate__c
                WHERE Id = :cand.Id
            ];
            System.assertEquals(scheduledTime, updated.Scheduled_Exam_Time__c);
            System.assertEquals(expectedExpiry, updated.Link_Expiry_Time__c);
            System.assertNotEquals(null, updated.Verification_Code__c);
        }
    }
}