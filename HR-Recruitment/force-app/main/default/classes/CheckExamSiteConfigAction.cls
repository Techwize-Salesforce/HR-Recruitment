/**
 * CheckExamSiteConfigAction
 * Invocable action used by the Schedule_Candidate_Exam Screen Flow to verify
 * that an Exam Site has been configured in HR360 Setup before scheduling.
 */
public with sharing class CheckExamSiteConfigAction {

    public class SiteConfigResult {
        @InvocableVariable(label='Is Site Configured')
        public Boolean isConfigured;

        @InvocableVariable(label='Final Exam URL')
        public String finalExamUrl;

        @InvocableVariable(label='Error Message')
        public String errorMessage;
    }

    @InvocableMethod(
        label='Check Exam Site Configuration'
        description='Returns whether the Exam Site is configured in HR360 Setup.'
    )
    public static List<SiteConfigResult> checkSiteConfig() {
        Exam_Site_Config__c siteCfg = Exam_Site_Config__c.getOrgDefaults();
        SiteConfigResult res = new SiteConfigResult();
        if (siteCfg != null && siteCfg.Is_Configured__c == true && String.isNotBlank(siteCfg.Final_Exam_URL__c)) {
            res.isConfigured = true;
            res.finalExamUrl = siteCfg.Final_Exam_URL__c;
        } else {
            res.isConfigured = false;
            res.errorMessage = 'No exam site is configured. Please configure the Exam Site in the HR360 Setup tab before scheduling an exam.';
        }
        return new List<SiteConfigResult>{ res };
    }
}
