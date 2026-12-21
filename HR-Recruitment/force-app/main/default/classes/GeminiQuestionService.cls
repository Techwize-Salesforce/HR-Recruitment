public without sharing class GeminiQuestionService
{
    private static final String BASE_URL = LLM_Base_URL__mdt.getInstance('Gemini').Base_URL__c;

    public static List<String> generateQuestions(String resumeText, Integer numQuestions, String jobDescriptionText)
    {
        return generateQuestions(resumeText, numQuestions, jobDescriptionText, LLMQuestionUtil.getActiveConfig());
    }

    public static List<String> generateQuestions(String resumeText, Integer numQuestions, String jobDescriptionText, AI_Config__c cfg)
    {
        if (String.isBlank(resumeText))
        {
            throw new AuraHandledException('Resume text is required');
        }
        if (numQuestions == null || numQuestions <= 0)
        {
            numQuestions = 10;
        }

        String safeResume = LLMQuestionUtil.truncateResume(resumeText);
        String responseText = generateJson(
            LLMQuestionUtil.buildSystemPrompt(numQuestions, null),
            LLMQuestionUtil.buildUserPrompt(safeResume, jobDescriptionText, numQuestions),
            LLMQuestionUtil.buildGeminiSchema(),
            0.2,
            cfg
        );
        return LLMQuestionUtil.parseQuestions(responseText, numQuestions);
    }

    public static String generateJson(String systemPrompt, String userPrompt, Map<String, Object> responseSchema, Decimal temperature, AI_Config__c cfg)
    {
        if (cfg == null || String.isBlank(cfg.API_Key__c))
        {
            throw new AuraHandledException('Gemini API key is not configured. Please contact your administrator.');
        }
        if (String.isBlank(cfg.Model__c))
        {
            throw new AuraHandledException('Gemini model is not configured. Please contact your administrator.');
        }
        String model = cfg.Model__c;

        Map<String, Object> body = new Map<String, Object>();
        body.put('systemInstruction', new Map<String, Object>{
            'parts' => new List<Object>{ new Map<String, Object>{ 'text' => systemPrompt } }
        });
        body.put('contents', new List<Object>{
            new Map<String, Object>{
                'role' => 'user',
                'parts' => new List<Object>{ new Map<String, Object>{ 'text' => userPrompt } }
            }
        });
        body.put('generationConfig', new Map<String, Object>{
            'temperature' => (temperature == null ? 0.2 : temperature),
            'responseMimeType' => 'application/json',
            'responseSchema' => responseSchema
        });

        HttpRequest req = new HttpRequest();
        req.setEndpoint(BASE_URL + EncodingUtil.urlEncode(model, 'UTF-8') + ':generateContent');
        req.setMethod('POST');
        req.setHeader('Content-Type', 'application/json');
        req.setHeader('x-goog-api-key', cfg.API_Key__c); // key in header, not in URL (keeps it out of logs)
        req.setBody(JSON.serialize(body));
        req.setTimeout(120000);

        HttpResponse res;
        try
        {
            res = new Http().send(req);
        }
        catch (Exception e)
        {
            ErrorLogService.log('GeminiQuestionService', 'generateJson', e);
            throw new AuraHandledException('Could not reach Gemini: ' + e.getMessage());
        }

        System.debug('Gemini status: ' + res.getStatusCode());
        if (res.getStatusCode() != 200)
        {
            throw new AuraHandledException(LLMQuestionUtil.friendlyError('Gemini', res));
        }

        return extractText(res.getBody());
    }

    private static String extractText(String responseBody)
    {
        Map<String, Object> resp = (Map<String, Object>) JSON.deserializeUntyped(responseBody);
        List<Object> candidates = (List<Object>) resp.get('candidates');

        if (candidates == null || candidates.isEmpty())
        {
            Map<String, Object> fb = (Map<String, Object>) resp.get('promptFeedback');
            String reason = (fb != null) ? (String) fb.get('blockReason') : null;
            throw new AuraHandledException('Gemini returned no result' + (reason != null ? ' (blocked: ' + reason + ')' : '') + '.');
        }

        Map<String, Object> content = (Map<String, Object>) ((Map<String, Object>) candidates[0]).get('content');
        List<Object> parts = (content != null) ? (List<Object>) content.get('parts') : null;
        if (parts == null || parts.isEmpty())
        {
            throw new AuraHandledException('Gemini returned an empty response. Please try again.');
        }

        String text = '';
        for (Object p : parts)
        {
            Map<String, Object> part = (Map<String, Object>) p;
            if (part.get('thought') != true && part.get('text') != null)
            {
                text += (String) part.get('text');
            }
        }
        return text;
    }
}
