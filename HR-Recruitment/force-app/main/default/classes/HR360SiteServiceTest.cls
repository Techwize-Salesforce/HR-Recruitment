@IsTest
private class HR360SiteServiceTest {

    @IsTest
    static void validatorsAndUrlHelpers_coverEdgeCases() {
        System.assertEquals(true, HR360SiteService.isValidType(HR360SiteService.TYPE_EXP));
        System.assertEquals(true, HR360SiteService.isValidType(HR360SiteService.TYPE_SF));
        System.assertEquals(false, HR360SiteService.isValidType('other'));
        System.assertEquals(false, HR360SiteService.isValidType(null));

        System.assertEquals(true, HR360SiteService.isValidPath('/exam'));
        System.assertEquals(false, HR360SiteService.isValidPath('/'));
        System.assertEquals(false, HR360SiteService.isValidPath('exam'));
        System.assertEquals(false, HR360SiteService.isValidPath('/exam page'));
        System.assertEquals(false, HR360SiteService.isValidPath(''));

        System.assertEquals(null, HR360SiteService.buildUrl(null, '/exam'));
        System.assertEquals('https://example.my.site.com', HR360SiteService.buildUrl('https://example.my.site.com/', null));
        System.assertEquals('https://example.my.site.com/exam', HR360SiteService.buildUrl('https://example.my.site.com/', '/exam'));

        System.assertEquals(null, HR360SiteService.fromLoginUrl(null));
        System.assertEquals('https://example.my.site.com/s', HR360SiteService.fromLoginUrl('https://example.my.site.com/s/login'));
        System.assertEquals('https://example.my.site.com/s', HR360SiteService.fromLoginUrl('https://example.my.site.com/s/login/?ec=302'));
    }

    @IsTest
    static void getActiveSites_executesRealQueriesWithoutMock() {
        HR360SiteService.testSites = null;

        Test.startTest();
        List<HR360SiteService.SiteOption> expSites = HR360SiteService.getActiveSites(HR360SiteService.TYPE_EXP);
        List<HR360SiteService.SiteOption> sfSites = HR360SiteService.getActiveSites(HR360SiteService.TYPE_SF);
        Test.stopTest();

        System.assertNotEquals(null, expSites);
        System.assertNotEquals(null, sfSites);
    }

    @IsTest
    static void populateExperienceDefaultPaths_andFindSite_handleMissingIds() {
        HR360SiteService.SiteOption opt = new HR360SiteService.SiteOption();
        opt.id = '0DB000000000001AAA';
        opt.name = 'Test Site';
        opt.baseUrl = 'https://example.my.site.com/s';

        Map<Id, HR360SiteService.SiteOption> byNetId = new Map<Id, HR360SiteService.SiteOption>{
            (Id) opt.id => opt
        };
        HR360SiteService.populateExperienceDefaultPaths(byNetId);

        HR360SiteService.testSites = new List<HR360SiteService.SiteOption>{ opt };
        System.assertEquals(opt, HR360SiteService.findSite(HR360SiteService.TYPE_EXP, opt.id));
        System.assertEquals(null, HR360SiteService.findSite(HR360SiteService.TYPE_EXP, '0DB000000000999AAA'));
        HR360SiteService.testSites = null;
    }

    @IsTest
    static void helperBuilders_coverSiteOptionMapping() {
        Id netId = '0DB000000000001AAA';
        HR360SiteService.SiteOption expOpt = HR360SiteService.buildExperienceSiteOption(
            netId, 'Portal', 'https://example.my.site.com/portal/s/login'
        );
        System.assertEquals('https://example.my.site.com/portal/s', expOpt.baseUrl);

        Map<Id, HR360SiteService.SiteOption> byNetId = new Map<Id, HR360SiteService.SiteOption>{ netId => expOpt };
        HR360SiteService.applyNavTarget(byNetId, netId, '/exam');
        System.assertEquals('/exam', expOpt.defaultPath);
        HR360SiteService.applyNavTarget(byNetId, netId, '/other');
        System.assertEquals('/exam', expOpt.defaultPath);

        Id siteId1 = '0DM000000000001AAA';
        List<Site> fakeSites = (List<Site>) JSON.deserialize(
            '[{"Id":"0DM000000000001AAA","MasterLabel":"Exam Site","UrlPathPrefix":"exam"},' +
            '{"Id":"0DM000000000002AAA","MasterLabel":"No Domain Site"}]',
            List<Site>.class
        );
        Map<Id, String> domains = new Map<Id, String>{ siteId1 => 'example.my.site.com' };

        List<HR360SiteService.SiteOption> sfOpts = HR360SiteService.buildSalesforceSiteOptions(
            fakeSites, domains, '/ExamPlatform'
        );
        System.assertEquals(1, sfOpts.size());
        System.assertEquals('https://example.my.site.com/exam', sfOpts[0].baseUrl);
        System.assertEquals('/ExamPlatform', sfOpts[0].defaultPath);
    }
}
