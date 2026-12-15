@isTest
private class ClaudeQuestionServiceTest
{
    @TestSetup
    static void setup()
    {
        HRTestDataFactory.createAiConfig('claude', 'claude-test', 'test-claude-key', '2023-06-01');
    }

    private static Boolean callThrows(String resume, Integer n)
    {
        try
        {
            ClaudeQuestionService.generateQuestions(resume, n, 'jd text');
            return false;
        }
        catch (AuraHandledException e)
        {
            return true;
        }
    }

    @isTest
    static void success_returnsQuestionsAndSendsHeaders()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.claudeBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = ClaudeQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();

        System.assertEquals(2, qs.size());
        System.assertEquals('test-claude-key', HRTestDataFactory.lastRequest.getHeader('x-api-key'));
        System.assertEquals('2023-06-01', HRTestDataFactory.lastRequest.getHeader('anthropic-version'));
        String body = HRTestDataFactory.lastRequest.getBody();
        System.assert(body.contains('claude-test'));
        System.assert(body.contains('output_config'));
        System.assert(!body.contains('temperature'), 'Claude 5.x rejects temperature');
    }

    @isTest
    static void success_ignoresNonTextBlocks()
    {
        String body = JSON.serialize(new Map<String, Object>{
            'stop_reason' => 'end_turn',
            'content' => new List<Object>{
                new Map<String, Object>{ 'type' => 'thinking', 'thinking' => 'private reasoning' },
                new Map<String, Object>{ 'type' => 'text', 'text' => HRTestDataFactory.OK_JSON }
            }
        });
        HRTestDataFactory.setMock(200, body);
        Test.startTest();
        List<String> qs = ClaudeQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size());
    }

    @isTest
    static void success_nullCountDefaultsToTen()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.claudeBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = ClaudeQuestionService.generateQuestions('resume text', null, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size());
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('EXACTLY 10'));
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

        HRTestDataFactory.createAiConfig('claude', 'claude-test', '', '2023-06-01');
        System.assert(callThrows('resume text', 2), 'config without API key');
    }

    @isTest
    static void mismatch_throws()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.claudeBody(HRTestDataFactory.NO_MATCH_JSON));
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @isTest
    static void refusalAndTruncation_throw()
    {
        Test.startTest();
        HRTestDataFactory.setMock(200, '{"stop_reason":"refusal","content":[]}');
        System.assert(callThrows('resume text', 2), 'refusal');

        HRTestDataFactory.setMock(200, '{"stop_reason":"max_tokens","content":[{"type":"text","text":"{\\"threshold\\":80"}]}');
        System.assert(callThrows('resume text', 2), 'cut off at max_tokens');
        Test.stopTest();
    }

    @isTest
    static void emptyContent_throws()
    {
        Test.startTest();
        HRTestDataFactory.setMock(200, '{"stop_reason":"end_turn","content":[]}');
        System.assert(callThrows('resume text', 2), 'empty content array');

        HRTestDataFactory.setMock(200, '{"stop_reason":"end_turn"}');
        System.assert(callThrows('resume text', 2), 'no content key');
        Test.stopTest();
    }

    @isTest
    static void httpErrors_throw()
    {
        Test.startTest();
        for (Integer code : new List<Integer>{ 400, 401, 404, 429, 500, 529 })
        {
            HRTestDataFactory.setMock(code, '{"error":{"message":"api says no"}}');
            System.assert(callThrows('resume text', 2), 'status ' + code);
        }
        Test.stopTest();
    }
}