@IsTest
private class LLMQuestionUtilTest
{
    private static Boolean parseThrows(String modelText, Integer n)
    {
        try
        {
            LLMQuestionUtil.parseQuestions(modelText, n);
            return false;
        }
        catch (AuraHandledException e)
        {
            return true;
        }
    }

    private static HttpResponse response(Integer status, String body)
    {
        HttpResponse res = new HttpResponse();
        res.setStatusCode(status);
        res.setBody(body);
        return res;
    }

    @IsTest
    static void truncateResume_cutsLongTextOnly()
    {
        System.assertEquals(LLMQuestionUtil.MAX_RESUME_CHARS, LLMQuestionUtil.truncateResume('a'.repeat(LLMQuestionUtil.MAX_RESUME_CHARS + 500)).length());
        System.assertEquals('short resume', LLMQuestionUtil.truncateResume('short resume'));
    }

    @IsTest
    static void buildSystemPrompt_includesCountAndExtraNote()
    {
        String withNote = LLMQuestionUtil.buildSystemPrompt(3, 'EXTRA_NOTE_TEXT');
        System.assert(withNote.contains('EXACTLY 3'));
        System.assert(withNote.contains('>= ' + LLMQuestionUtil.MATCH_THRESHOLD));
        System.assert(withNote.contains('EXTRA_NOTE_TEXT'));

        String withoutNote = LLMQuestionUtil.buildSystemPrompt(5, null);
        System.assert(withoutNote.contains('EXACTLY 5'));
        System.assert(!withoutNote.contains('EXTRA_NOTE_TEXT'));
    }

    @IsTest
    static void buildUserPrompt_handlesNullJobDescription()
    {
        String prompt = LLMQuestionUtil.buildUserPrompt('resume body', null, 4);
        System.assert(prompt.contains('Required number of questions: 4'));
        System.assert(prompt.contains('resume body'));

        String withJd = LLMQuestionUtil.buildUserPrompt('resume body', 'jd body', 4);
        System.assert(withJd.contains('jd body'));
    }

    @IsTest
    static void buildStrictSchema_requiresAllKeys()
    {
        Map<String, Object> schema = LLMQuestionUtil.buildStrictSchema();
        System.assertEquals('object', schema.get('type'));
        System.assertEquals(false, schema.get('additionalProperties'));
        System.assertEquals(3, ((List<Object>) schema.get('required')).size());
        Map<String, Object> props = (Map<String, Object>) schema.get('properties');
        System.assert(props.containsKey('threshold'));
        System.assert(props.containsKey('message'));
        System.assert(props.containsKey('questions'));
    }

    @IsTest
    static void parseQuestions_returnsQuestions()
    {
        List<String> qs = LLMQuestionUtil.parseQuestions(HRTestDataFactory.OK_JSON, 5);
        System.assertEquals(2, qs.size());
        System.assertEquals('Q1?', qs[0]);
    }

    @IsTest
    static void parseQuestions_capsAtRequestedCount()
    {
        System.assertEquals(2, LLMQuestionUtil.parseQuestions(HRTestDataFactory.THREE_Q_JSON, 2).size());
    }

    @IsTest
    static void parseQuestions_toleratesMarkdownFence()
    {
        String fenced = '```json\n' + HRTestDataFactory.OK_JSON + '\n```';
        System.assertEquals(2, LLMQuestionUtil.parseQuestions(fenced, 5).size());
    }

    @IsTest
    static void parseQuestions_skipsBlankQuestions()
    {
        String json = '{"threshold":80,"questions":[{"index":1,"question":"  "},{"index":2,"question":" Real? "}]}';
        List<String> qs = LLMQuestionUtil.parseQuestions(json, 5);
        System.assertEquals(1, qs.size());
        System.assertEquals('Real?', qs[0]);
    }

    @IsTest
    static void parseQuestions_mismatchThrows()
    {
        System.assert(parseThrows(HRTestDataFactory.NO_MATCH_JSON, 2), 'AI message present');
        System.assert(parseThrows('{"threshold":10}', 2), 'no message and no questions');
    }

    @IsTest
    static void parseQuestions_unreadableThrows()
    {
        System.assert(parseThrows('this is not json', 2));
        System.assert(parseThrows(null, 2));
    }

    @IsTest
    static void cleanJson_extractsObject()
    {
        System.assertEquals('{"a":1}', LLMQuestionUtil.cleanJson('noise {"a":1} noise'));
        System.assertEquals('', LLMQuestionUtil.cleanJson(null));
        System.assertEquals('no braces', LLMQuestionUtil.cleanJson('no braces'));
    }

    @IsTest
    static void friendlyError_mapsStatusCodes()
    {
        String body = '{"error":{"message":"detail from api"}}';

        System.assert(LLMQuestionUtil.friendlyError('Acme', response(401, body)).contains('rejected the API key'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(429, body)).contains('rate/quota'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(429, body)).contains('detail from api'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(400, body)).contains('rejected the request'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(403, body)).contains('rejected the request'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(404, body)).contains('rejected the request'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(503, body)).contains('temporarily unavailable'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(418, body)).contains('error 418'));
        System.assert(LLMQuestionUtil.friendlyError('Acme', response(401, 'not json')).contains('Acme'));
    }
}