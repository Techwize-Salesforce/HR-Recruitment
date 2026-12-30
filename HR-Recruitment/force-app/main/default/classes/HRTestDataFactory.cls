@IsTest
public class HRTestDataFactory
{
    public static final String RESUME_EMAIL = 'jane.doe@example.com';
    public static final String RESUME_TEXT = 'Jane Doe ' + RESUME_EMAIL + ' Senior Salesforce Developer with 8 years of Apex, LWC and SOQL experience.';

    public static final String OK_JSON = '{"threshold":80,"message":"","questions":[{"index":1,"question":"Q1?"},{"index":2,"question":"Q2?"}]}';
    public static final String THREE_Q_JSON = '{"threshold":80,"message":"","questions":[{"index":1,"question":"Q1?"},{"index":2,"question":"Q2?"},{"index":3,"question":"Q3?"}]}';
    public static final String NO_MATCH_JSON = '{"threshold":20,"message":"No match","questions":[]}';

    // The last request the mock saw, so tests can check which provider / key / headers were used
    public static HttpRequest lastRequest;

    public class LLMHttpMock implements HttpCalloutMock
    {
        private Integer status;
        private String payload;

        public LLMHttpMock(Integer status, String payload)
        {
            this.status = status;
            this.payload = payload;
        }

        public HttpResponse respond(HttpRequest req)
        {
            HRTestDataFactory.lastRequest = req;
            HttpResponse res = new HttpResponse();
            res.setStatusCode(status);
            res.setBody(payload);
            return res;
        }
    }

    public static void setMock(Integer status, String payload)
    {
        Test.setMock(HttpCalloutMock.class, new LLMHttpMock(status, payload));
    }

    // ---------------------------------------------------------------- provider response bodies

    public static String geminiBody(String innerJson)
    {
        return JSON.serialize(new Map<String, Object>{
            'candidates' => new List<Object>{
                new Map<String, Object>{
                    'content' => new Map<String, Object>{
                        'parts' => new List<Object>{ new Map<String, Object>{ 'text' => innerJson } }
                    }
                }
            }
        });
    }

    public static String openAiBody(String innerJson)
    {
        return JSON.serialize(new Map<String, Object>{
            'choices' => new List<Object>{
                new Map<String, Object>{
                    'finish_reason' => 'stop',
                    'message' => new Map<String, Object>{ 'content' => innerJson }
                }
            }
        });
    }

    public static String claudeBody(String innerJson)
    {
        return JSON.serialize(new Map<String, Object>{
            'stop_reason' => 'end_turn',
            'content' => new List<Object>{ new Map<String, Object>{ 'type' => 'text', 'text' => innerJson } }
        });
    }

    // ---------------------------------------------------------------- records

    // Optional fields: if one is missing / has another type in a given org, skip it instead of failing the test
    public static void trySet(SObject rec, String fieldName, Object value)
    {
        try
        {
            rec.put(fieldName, value);
        }
        catch (Exception e)
        {
            System.debug('Skipped optional test field ' + fieldName + ': ' + e.getMessage());
        }
    }

    private static Boolean adminPermAssigned = false;

    public static void ensureAdminPermissions()
    {
        if (adminPermAssigned)
        {
            return;
        }
        adminPermAssigned = true;

        List<PermissionSet> psList = [
            SELECT Id
            FROM PermissionSet
            WHERE Name = 'HR360_Admin_Access'
            LIMIT 1
        ];
        if (psList.isEmpty())
        {
            return;
        }
        Id psId = psList[0].Id;
        Id uid = UserInfo.getUserId();
        List<PermissionSetAssignment> existing = [
            SELECT Id
            FROM PermissionSetAssignment
            WHERE AssigneeId = :uid AND PermissionSetId = :psId
            LIMIT 1
        ];
        if (existing.isEmpty())
        {
            System.runAs(new User(Id = uid))
            {
                insert new PermissionSetAssignment(AssigneeId = uid, PermissionSetId = psId);
            }
        }
    }

    public static AI_Config__c createAiConfig(String provider, String model, String apiKey, String apiVersion)
    {
        ensureAdminPermissions();
        AI_Config__c cfg = new AI_Config__c(Name = provider, Provider__c = provider, Model__c = model, API_Key__c = apiKey, API_Version__c = apiVersion);
        trySet(cfg, 'Is_Configured__c', true);
        insert cfg;
        return cfg;
    }

    public static Technology__c createTechnology(String name, Integer numberOfQuestions, Integer duration)
    {
        ensureAdminPermissions();
        Technology__c tech = new Technology__c(Name = name, Number_Of_Questions__c = numberOfQuestions, Duration__c = duration);
        insert tech;
        return tech;
    }

    public static Contact createRecruiter(String fName, String lName, String email)
    {
        Contact recruiter = new Contact(FirstName = fName, LastName = lName, Email = email);
        insert recruiter;
        return recruiter;
    }

    public static Job_Description__c createJobDescription(Id technologyId, Id recruiterId)
    {
        ensureAdminPermissions();
        Job_Description__c jd = new Job_Description__c(Name = 'Senior Salesforce Developer', Technology__c = technologyId, Recruiter_Name__c = recruiterId);
        trySet(jd, 'Min_Experience__c', 2);
        trySet(jd, 'Max_Experience__c', 8);
        trySet(jd, 'Mandatory_Skills__c', 'Apex, LWC, SOQL');
        trySet(jd, 'Bonus_Skills__c', 'CPQ');
        trySet(jd, 'Description__c', 'Build and maintain Salesforce solutions.');
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            insert jd;
        }
        return jd;
    }

    public static Candidate__c createCandidate(String email, Id jobDescriptionId, String technologyName, String resumeText, String testStatus)
    {
        ensureAdminPermissions();
        Candidate__c cand = new Candidate__c(
            Candidate_Email__c = email,
            Resume_File_Name__c = 'resume.pdf',
            Technology_Name__c = technologyName,
            Job_Description__c = jobDescriptionId,
            Resume_Text__c = resumeText
        );
        if (String.isNotBlank(testStatus))
        {
            cand.Test_Status__c = testStatus;
        }
        System.runAs(new User(Id = UserInfo.getUserId()))
        {
            insert cand;
        }
        return cand;
    }

    // Saves a file and links it to a record. Returns the ContentDocumentId.
    public static Id attachFile(Id parentId, String fileName)
    {
        ContentVersion cv = new ContentVersion(Title = fileName.substringBeforeLast('.'), PathOnClient = fileName, VersionData = Blob.valueOf('old resume'));
        insert cv;
        Id docId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :cv.Id LIMIT 1].ContentDocumentId;
        insert new ContentDocumentLink(ContentDocumentId = docId, LinkedEntityId = parentId, ShareType = 'V');
        return docId;
    }
}