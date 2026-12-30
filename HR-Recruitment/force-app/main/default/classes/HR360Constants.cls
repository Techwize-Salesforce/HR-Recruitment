/**
 * HR360Constants
 * Used by HR360PostInstall and HR360SetupController.
 */
public with sharing class HR360Constants {

    public static final String PROVIDER_CLAUDE = 'claude';
    public static final String PROVIDER_OPENAI = 'openai';
    public static final String PROVIDER_GEMINI = 'gemini';

    public static final String STR_XAPI = 'Authorization';
    public static final String STR_BRR = 'Bearer';

    public static final List<String> PROVIDER_ORDER = new List<String>{
        PROVIDER_CLAUDE, PROVIDER_OPENAI, PROVIDER_GEMINI
    };

    public static final Set<String> VALID_PROVIDERS = new Set<String>(PROVIDER_ORDER);

    public static final Map<String, String> DEFAULT_MODELS = new Map<String, String>{
        PROVIDER_CLAUDE => 'claude-haiku-5-5',
        PROVIDER_OPENAI => 'gpt-6-astra',
        PROVIDER_GEMINI => 'gemini-3.1-flash-lite'
    };
}