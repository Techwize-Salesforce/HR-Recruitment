global without sharing class HR360PostInstall implements InstallHandler {

    global void onInstall(InstallContext context) {
        initializeAiConfigDefaults();
    }

    @TestVisible
    private static void initializeAiConfigDefaults() {
        Map<String, AI_Config__c> existing = AI_Config__c.getAll();
        List<AI_Config__c> toUpsert = new List<AI_Config__c>();

        for (String provider : HR360Constants.PROVIDER_ORDER) {
            String defaultModel = HR360Constants.DEFAULT_MODELS.get(provider);

            if (!existing.containsKey(provider)) {
                toUpsert.add(new AI_Config__c(
                    Name = provider,
                    Provider__c = provider,
                    Model__c = defaultModel,
                    API_Key__c = null,
                    Is_Configured__c = false
                ));
                continue;
            }

            AI_Config__c row = existing.get(provider);
            Boolean changed = false;
            if (String.isBlank(row.Provider__c)) { row.Provider__c = provider; changed = true; }
            if (String.isBlank(row.Model__c))    { row.Model__c = defaultModel; changed = true; }
            if (changed) { toUpsert.add(row); }
        }

        if (!toUpsert.isEmpty()) {
            upsert toUpsert;
        }
    }
}