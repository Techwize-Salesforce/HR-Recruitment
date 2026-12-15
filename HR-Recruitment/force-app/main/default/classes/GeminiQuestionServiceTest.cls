@isTest
private class GeminiQuestionServiceTest
{
    @TestSetup
    static void setup()
    {
        HRTestDataFactory.createAiConfig('gemini', 'gemini-test', 'test-gemini-key', '');
    }

    private static Boolean callThrows(String resume, Integer n)
    {
        try
        {
            GeminiQuestionService.generateQuestions(resume, n, 'jd text');
            return false;
        }
        catch (AuraHandledException e)
        {
            return true;
        }
    }

    @isTest
    static void success_returnsQuestionsAndSendsKeyInHeader()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = GeminiQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();

        System.assertEquals(2, qs.size());
        System.assertEquals('test-gemini-key', HRTestDataFactory.lastRequest.getHeader('x-goog-api-key'));
        System.assertEquals('POST', HRTestDataFactory.lastRequest.getMethod());
        System.assert(HRTestDataFactory.lastRequest.getEndpoint().contains('gemini-test'), 'model name goes in the URL');
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('responseSchema'));
    }

    @isTest
    static void success_capsQuestionsAtRequestedCount()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.THREE_Q_JSON));
        Test.startTest();
        List<String> qs = GeminiQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size());
    }

    @isTest
    static void success_nullCountDefaultsToTen()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = GeminiQuestionService.generateQuestions('resume text', null, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size(), 'mock returns 2, default cap of 10 does not trim');
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('EXACTLY 10'));
    }

    @isTest
    static void success_ignoresThoughtParts()
    {
        String body = JSON.serialize(new Map<String, Object>{
            'candidates' => new List<Object>{
                new Map<String, Object>{
                    'content' => new Map<String, Object>{
                        'parts' => new List<Object>{
                            new Map<String, Object>{ 'thought' => true, 'text' => 'internal reasoning, not JSON' },
                            new Map<String, Object>{ 'text' => HRTestDataFactory.OK_JSON }
                        }
                    }
                }
            }
        });
        HRTestDataFactory.setMock(200, body);
        Test.startTest();
        List<String> qs = GeminiQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size());
    }

    @isTest
    static void blankResume_throws()
    {
        System.assert(callThrows('', 2));
        System.assert(callThrows(null, 2));
    }

    @isTest
    static void missingOrKeylessConfig_throws()
    {
        delete [SELECT Id FROM AI_Config__c];
        System.assert(callThrows('resume text', 2), 'no config at all');

        HRTestDataFactory.createAiConfig('gemini', 'gemini-test', '', '');
        System.assert(callThrows('resume text', 2), 'config without API key');
    }

    @isTest
    static void mismatch_throws()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody(HRTestDataFactory.NO_MATCH_JSON));
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @isTest
    static void mismatchWithoutMessage_throws()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody('{"threshold":10}'));
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @isTest
    static void unreadableModelOutput_throws()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.geminiBody('definitely not json'));
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @isTest
    static void emptyOrBlockedResponses_throw()
    {
        Test.startTest();
        HRTestDataFactory.setMock(200, '{"candidates":[],"promptFeedback":{"blockReason":"SAFETY"}}');
        System.assert(callThrows('resume text', 2), 'blocked prompt');

        HRTestDataFactory.setMock(200, '{"candidates":[]}');
        System.assert(callThrows('resume text', 2), 'no candidates, no feedback');

        HRTestDataFactory.setMock(200, '{"candidates":[{"content":{"parts":[]}}]}');
        System.assert(callThrows('resume text', 2), 'empty parts');
        Test.stopTest();
    }

    @isTest
    static void httpErrors_throw()
    {
        Test.startTest();
        for (Integer code : new List<Integer>{ 400, 403, 429, 500, 503, 418 })
        {
            HRTestDataFactory.setMock(code, '{"error":{"message":"api says no"}}');
            System.assert(callThrows('resume text', 2), 'status ' + code);
        }
        HRTestDataFactory.setMock(500, 'not json at all');
        System.assert(callThrows('resume text', 2), 'error body that is not JSON');
        Test.stopTest();
    }
}