@IsTest
private class OpenAIQuestionServiceTest
{
    @TestSetup
    static void setup()
    {
        HRTestDataFactory.createAiConfig('openai', 'gpt-test', 'test-openai-key', '');
    }

    private static Boolean callThrows(String resume, Integer n)
    {
        try
        {
            OpenAIQuestionService.generateQuestions(resume, n, 'jd text');
            return false;
        }
        catch (AuraHandledException e)
        {
            return true;
        }
    }

    @IsTest
    static void success_returnsQuestionsAndSendsBearerKey()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.openAiBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = OpenAIQuestionService.generateQuestions('resume text', 2, 'jd text');
        Test.stopTest();

        System.assertEquals(2, qs.size());
        System.assertEquals('Bearer test-openai-key', HRTestDataFactory.lastRequest.getHeader('Authorization'));
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('gpt-test'));
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('json_schema'));
        System.assert(!HRTestDataFactory.lastRequest.getBody().contains('temperature'), 'temperature must not be sent');
    }

    @IsTest
    static void success_nullCountDefaultsToTen()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.openAiBody(HRTestDataFactory.OK_JSON));
        Test.startTest();
        List<String> qs = OpenAIQuestionService.generateQuestions('resume text', 0, 'jd text');
        Test.stopTest();
        System.assertEquals(2, qs.size());
        System.assert(HRTestDataFactory.lastRequest.getBody().contains('EXACTLY 10'));
    }

    @IsTest
    static void blankResume_throws()
    {
        System.assert(callThrows('', 2));
        System.assert(callThrows(null, 2));
    }

    @IsTest
    static void missingOrKeylessConfig_throws()
    {
        delete [SELECT Id FROM AI_Config__c];
        System.assert(callThrows('resume text', 2), 'no config at all');

        HRTestDataFactory.createAiConfig('openai', 'gpt-test', '', '');
        System.assert(callThrows('resume text', 2), 'config without API key');
    }

    @IsTest
    static void mismatch_throws()
    {
        HRTestDataFactory.setMock(200, HRTestDataFactory.openAiBody(HRTestDataFactory.NO_MATCH_JSON));
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @IsTest
    static void refusal_throws()
    {
        String body = JSON.serialize(new Map<String, Object>{
            'choices' => new List<Object>{
                new Map<String, Object>{
                    'finish_reason' => 'stop',
                    'message' => new Map<String, Object>{ 'content' => null, 'refusal' => 'I cannot help with that' }
                }
            }
        });
        HRTestDataFactory.setMock(200, body);
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @IsTest
    static void truncatedOutput_throws()
    {
        String body = JSON.serialize(new Map<String, Object>{
            'choices' => new List<Object>{
                new Map<String, Object>{
                    'finish_reason' => 'length',
                    'message' => new Map<String, Object>{ 'content' => '{"threshold":80,"questions":[' }
                }
            }
        });
        HRTestDataFactory.setMock(200, body);
        Test.startTest();
        Boolean thrown = callThrows('resume text', 2);
        Test.stopTest();
        System.assert(thrown);
    }

    @IsTest
    static void emptyResponses_throw()
    {
        Test.startTest();
        HRTestDataFactory.setMock(200, '{"choices":[]}');
        System.assert(callThrows('resume text', 2), 'no choices');

        HRTestDataFactory.setMock(200, '{"choices":[{"finish_reason":"stop","message":{"content":""}}]}');
        System.assert(callThrows('resume text', 2), 'empty content');

        HRTestDataFactory.setMock(200, '{"choices":[{"finish_reason":"stop"}]}');
        System.assert(callThrows('resume text', 2), 'no message');
        Test.stopTest();
    }

    @IsTest
    static void httpErrors_throw()
    {
        Test.startTest();
        for (Integer code : new List<Integer>{ 400, 401, 404, 429, 500 })
        {
            HRTestDataFactory.setMock(code, '{"error":{"message":"api says no"}}');
            System.assert(callThrows('resume text', 2), 'status ' + code);
        }
        Test.stopTest();
    }
}