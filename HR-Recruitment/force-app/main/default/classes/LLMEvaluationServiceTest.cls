@IsTest
private class LLMEvaluationServiceTest {

    private class MockEvaluationHttp implements HttpCalloutMock {
        private String provider;
        private Integer statusCode;

        MockEvaluationHttp(String provider, Integer statusCode) {
            this.provider = provider;
            this.statusCode = statusCode;
        }

        public HttpResponse respond(HttpRequest req) {
            HttpResponse res = new HttpResponse();
            res.setStatusCode(this.statusCode);
            res.setHeader('Content-Type', 'application/json');

            if (this.statusCode != 200) {
                res.setBody('{"error":{"message":"Mock API error"}}');
                return res;
            }

            List<Question_Answer__c> qas = [SELECT Id FROM Question_Answer__c ORDER BY CreatedDate ASC];
            List<Map<String, Object>> evals = new List<Map<String, Object>>();
            for (Question_Answer__c qa : qas) {
                evals.add(new Map<String, Object>{
                    'questionId' => qa.Id,
                    'score' => 4.0
                });
            }
            String payloadJson = JSON.serialize(new Map<String, Object>{ 'evaluations' => evals });

            if (this.provider == 'gemini') {
                res.setBody(JSON.serialize(new Map<String, Object>{
                    'candidates' => new List<Object>{
                        new Map<String, Object>{
                            'content' => new Map<String, Object>{
                                'parts' => new List<Object>{
                                    new Map<String, Object>{ 'text' => payloadJson }
                                }
                            }
                        }
                    }
                }));
            } else if (this.provider == 'openai') {
                res.setBody(JSON.serialize(new Map<String, Object>{
                    'choices' => new List<Object>{
                        new Map<String, Object>{
                            'finish_reason' => 'stop',
                            'message' => new Map<String, Object>{ 'content' => payloadJson }
                        }
                    }
                }));
            } else if (this.provider == 'claude') {
                res.setBody(JSON.serialize(new Map<String, Object>{
                    'stop_reason' => 'end_turn',
                    'content' => new List<Object>{
                        new Map<String, Object>{ 'type' => 'text', 'text' => payloadJson }
                    }
                }));
            }
            return res;
        }
    }

    private static Id createCandidateWithQuestions(String status) {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 10);
        Contact recruiter = HRTestDataFactory.createRecruiter('Test', 'Recruiter', 'recruiter@example.com');
        Job_Description__c jd = HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);

        Candidate__c cand = new Candidate__c(
            Candidate_Email__c = 'candidate@example.com',
            Job_Description__c = jd.Id,
            Technology_Name__c = 'Salesforce',
            Test_Status__c = status,
            Verification_Code__c = '123456'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert cand;

            List<Question_Answer__c> qas = new List<Question_Answer__c>();
            for (Integer i = 0; i < 3; i++) {
                qas.add(new Question_Answer__c(
                    Candidate__c = cand.Id,
                    Question__c = 'Question ' + i,
                    Answer__c = 'Answer ' + i
                ));
            }
            insert qas;
        }
        return cand.Id;
    }

    private static void setupAiConfig(String activeProvider) {
        insert new List<AI_Config__c>{
            new AI_Config__c(
                Name = 'gemini',
                Provider__c = 'gemini',
                Model__c = 'gemini-2.5-flash',
                API_Key__c = 'test-gemini-key-12345',
                Is_Configured__c = (activeProvider == 'gemini')
            ),
            new AI_Config__c(
                Name = 'openai',
                Provider__c = 'openai',
                Model__c = 'gpt-4o-mini',
                API_Key__c = 'test-openai-key-12345',
                Is_Configured__c = (activeProvider == 'openai')
            ),
            new AI_Config__c(
                Name = 'claude',
                Provider__c = 'claude',
                Model__c = 'claude-3-5-haiku',
                API_Key__c = 'test-claude-key-12345',
                Is_Configured__c = (activeProvider == 'claude')
            )
        };
    }

    @IsTest
    static void testGeminiEvaluationAsync() {
        setupAiConfig('gemini');
        Id candId = createCandidateWithQuestions('Submitted');

        System.runAs(new User(Id = UserInfo.getUserId())) {
            Test.setMock(HttpCalloutMock.class, new MockEvaluationHttp('gemini', 200));
            Test.startTest();
            LLMEvaluationService.evaluateCandidateAsync(candId);
            Test.stopTest();

            Candidate__c updatedCand = [SELECT Test_Status__c, Overall_Score__c FROM Candidate__c WHERE Id = :candId];
            System.assertEquals('Evaluated', updatedCand.Test_Status__c);
            System.assertEquals(4.00, updatedCand.Overall_Score__c);

            for (Question_Answer__c qa : [SELECT Score__c FROM Question_Answer__c WHERE Candidate__c = :candId]) {
                System.assertEquals(4.0, qa.Score__c);
            }
        }
    }

    @IsTest
    static void testOpenAIEvaluation() {
        setupAiConfig('openai');
        Id candId = createCandidateWithQuestions('Submitted');

        System.runAs(new User(Id = UserInfo.getUserId())) {
            Test.setMock(HttpCalloutMock.class, new MockEvaluationHttp('openai', 200));
            Test.startTest();
            System.enqueueJob(new CandidateEvaluationQueueable(candId));
            Test.stopTest();

            Candidate__c updatedCand = [SELECT Test_Status__c, Overall_Score__c FROM Candidate__c WHERE Id = :candId];
            System.assertEquals('Evaluated', updatedCand.Test_Status__c);
            System.assertEquals(4.00, updatedCand.Overall_Score__c);
        }
    }

    @IsTest
    static void testClaudeEvaluation() {
        setupAiConfig('claude');
        Id candId = createCandidateWithQuestions('Submitted');

        System.runAs(new User(Id = UserInfo.getUserId())) {
            Test.setMock(HttpCalloutMock.class, new MockEvaluationHttp('claude', 200));
            Test.startTest();
            System.enqueueJob(new CandidateEvaluationQueueable(candId));
            Test.stopTest();

            Candidate__c updatedCand = [SELECT Test_Status__c, Overall_Score__c FROM Candidate__c WHERE Id = :candId];
            System.assertEquals('Evaluated', updatedCand.Test_Status__c);
            System.assertEquals(4.00, updatedCand.Overall_Score__c);
        }
    }

    @IsTest
    static void testEvaluationHttpError() {
        setupAiConfig('openai');
        createCandidateWithQuestions('Submitted');

        Test.setMock(HttpCalloutMock.class, new MockEvaluationHttp('openai', 429));
        Boolean threw = false;
        Test.startTest();
        try {
            LLMEvaluationService.evaluateCandidate('Salesforce', '[]');
        } catch (AuraHandledException e) {
            threw = true;
        }
        Test.stopTest();

        System.assert(threw, 'Expected AuraHandledException on HTTP 429');
    }
}
