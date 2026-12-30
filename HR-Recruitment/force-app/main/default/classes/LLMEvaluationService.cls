public without sharing class LLMEvaluationService
{
    @AuraEnabled
    public static void evaluateCandidateAsync(Id candidateId)
    {
        if (candidateId == null)
        {
            throw new AuraHandledException('Candidate Id is required.');
        }
        System.enqueueJob(new CandidateEvaluationQueueable(candidateId));
    }

    public static void evaluateAndSaveCandidate(Id candidateId, String technology, String answersJson)
    {
        Map<Id, Decimal> scoresByQuestionId = evaluateCandidate(technology, answersJson);

        List<Question_Answer__c> qaUpdates = new List<Question_Answer__c>();
        Decimal totalScore = 0;
        Integer count = 0;

        for (Id qaId : scoresByQuestionId.keySet())
        {
            Decimal score = scoresByQuestionId.get(qaId);
            qaUpdates.add(new Question_Answer__c(Id = qaId, Score__c = score));
            totalScore += score;
            count++;
        }

        if (!qaUpdates.isEmpty())
        {
            update as system qaUpdates;
        }

        if (count > 0 && candidateId != null)
        {
            Decimal avgScore = (totalScore / count).setScale(2);
            update as system new Candidate__c(
                Id = candidateId,
                Overall_Score__c = avgScore,
                Test_Status__c = 'Evaluated'
                
            );
        }
    }

    public static Map<Id, Decimal> evaluateCandidate(String technology, String answersJson)
    {
        AI_Config__c cfg = LLMQuestionUtil.getActiveConfig();
        String llm = cfg.Provider__c;
        String systemPrompt = LLMEvaluationUtil.buildSystemPrompt(technology);
        String userPrompt = LLMEvaluationUtil.buildUserPrompt(technology, answersJson);
        String responseText;

        if (llm == 'gemini')
        {
            responseText = GeminiQuestionService.generateJson(
                systemPrompt,
                userPrompt,
                LLMEvaluationUtil.buildGeminiSchema(),
                0.2,
                cfg
            );
        }
        else if (llm == 'openai')
        {
            responseText = OpenAIQuestionService.generateJson(
                systemPrompt,
                userPrompt,
                'candidate_evaluation',
                LLMEvaluationUtil.buildStrictSchema(),
                cfg
            );
        }
        else if (llm == 'claude')
        {
            responseText = ClaudeQuestionService.generateJson(
                systemPrompt,
                userPrompt,
                LLMEvaluationUtil.buildStrictSchema(),
                cfg
            );
        }
        else
        {
            throw new AuraHandledException('Unsupported LLM Name "' + cfg.Provider__c + '". Use Gemini, ChatGPT or Claude in LLM Configuration.');
        }

        return LLMEvaluationUtil.parseEvaluations(responseText);
    }
}