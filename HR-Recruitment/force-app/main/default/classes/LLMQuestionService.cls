public with sharing class LLMQuestionService
{
    public static List<String> generateQuestions(String resumeText, Integer numQuestions, String jobDescriptionText)
    {
        AI_Config__c cfg = LLMQuestionUtil.getActiveConfig();
        String llm = cfg.Provider__c;

        if (llm == 'gemini')
        {
            return GeminiQuestionService.generateQuestions(resumeText, numQuestions, jobDescriptionText, cfg);
        }
        else if (llm == 'openai')
        {
            return OpenAIQuestionService.generateQuestions(resumeText, numQuestions, jobDescriptionText, cfg);
        }
        else if (llm == 'claude')
        {
            return ClaudeQuestionService.generateQuestions(resumeText, numQuestions, jobDescriptionText, cfg);
        }

        throw new AuraHandledException('Unsupported LLM Name "' + cfg.Provider__c + '". Use Gemini, ChatGPT or Claude in LLM Configuration.');
    }
}
