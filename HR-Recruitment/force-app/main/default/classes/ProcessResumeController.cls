public with sharing class ProcessResumeController 
{
    // Max resume size accepted from the browser as base64 (Apex sync heap is 6 MB: base64 string + decoded blob must fit)
    private static final Integer MAX_FILE_BYTES = 2 * 1024 * 1024;
    private static final Integer MAX_RESUME_TEXT = Candidate__c.Resume_Text__c.getDescribe().getLength();

    @AuraEnabled(cacheable=true)
    public static List<Technology__C> getTechnologyNames() 
    {
        List<Technology__C> techList = [SELECT Id, Name FROM Technology__C WITH USER_MODE LIMIT 1000];
        return techList;
    }
    
    @AuraEnabled(cacheable=true)
    public static List<Job_Description__c> getJobDescriptions() 
    {
        List<Job_Description__c> jdList = [SELECT Id, Name, Technology__c FROM Job_Description__c WITH USER_MODE LIMIT 1000];
        System.debug(':: jdList :: ' + jdList);
        return jdList;
    }
    
    public static String sendVerificationCode(String canEmail, String recEmail) 
    {
        try 
        {
            List<Candidate__c> candidates = [SELECT Id, Candidate_Email__c FROM Candidate__c WHERE Candidate_Email__c = :canEmail WITH USER_MODE LIMIT 1];
            
            if (candidates.isEmpty()) 
            {
                return 'No candidate found with this email. Please contact recruiter.';
            }
            
            Candidate__c candidate = candidates[0];
            
            // Generate 6-digit random code
            Integer randomInt = Math.abs(Crypto.getRandomInteger());
            Integer positiveCode = Math.mod(randomInt, 1000000);
            String code = String.valueOf(positiveCode).leftPad(6, '0');
            
            // Save the code temporarily on candidate record
            candidate.Verification_Code__c = code;
            update as user candidate;
            
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new String[] { canEmail });
            mail.setCCAddresses(new String[] { recEmail });
            
            // Set a static from address (OWEA) if configured in org
            List<OrgWideEmailAddress> oweas = [SELECT Id FROM OrgWideEmailAddress WHERE Address = 'rohan@techwize.com' WITH SYSTEM_MODE LIMIT 1];
            if (!oweas.isEmpty())
            {
                mail.setOrgWideEmailAddressId(oweas[0].Id);
            }
            
            mail.setSubject('Next Step: Complete Your Screening Exam');
            Exam_Site_Config__c siteCfg = Exam_Site_Config__c.getOrgDefaults();
            if (siteCfg == null || siteCfg.Is_Configured__c != true || String.isBlank(siteCfg.Final_Exam_URL__c))
            {
                throw new AuraHandledException('No exam site is configured. Please configure the Exam Site in HR360 Setup first.');
            }
            String separator = siteCfg.Final_Exam_URL__c.contains('?') ? '&' : '?';
            String examLink = siteCfg.Final_Exam_URL__c + separator + 'email=' + EncodingUtil.urlEncode(canEmail, 'UTF-8');
            String htmlBody = ''
                + '<html><body style="font-family:Arial, sans-serif; color:#333;">'
                + '<p>Hello,</p>'
                + '<p>Thank you for submitting your CV. We have reviewed your application and are pleased to inform you that we’re interested in moving forward with your profile.</p>'
                + '<p>To proceed to the next stage of our selection process, please complete the initial screening exam using the link below:</p>'
                + '<p><a href="' + examLink + '" '
                + 'style="background-color:#1a73e8; color:#fff; padding:10px 18px; text-decoration:none; border-radius:5px; display:inline-block;">'
                + 'Start Screening Exam</a></p>'
                + '<p>Your verification code is: <b>' + code + '</b></p>'
                + '<p>Best regards,<br/>HR Team</p>'
                + '</body></html>';
            mail.setHtmlBody(htmlBody);
            mail.setPlainTextBody(
                'Hello,\n\n' +
                'Thank you for submitting your CV. We have reviewed your application and are pleased to inform you that we’re interested in moving forward with your profile.\n\n' +
                'To proceed to the next stage of our selection process, please complete the initial screening exam using the link below:\n' +
                examLink + '\n\n' +
                'Your verification code is: ' + code + '\n\n' +
                'Best regards,\nHR Team'
            );
            Messaging.sendEmail(new Messaging.SingleEmailMessage[] { mail });
            
            return code;
        } 
        catch (Exception e) 
        {
            ErrorLogService.log('ProcessResumeController', 'sendVerificationCode', e);
            System.debug('Error sending verification: ' + e.getMessage());
            throw new AuraHandledException('Failed to send verification code: ' + e.getMessage());
        }
    }
    
    // 1. Create Candidate record + save file + generate and save questions
    //    The file and its text both come from the browser (pdf.js / mammoth.js run in the LWC).
    @AuraEnabled
    public static Map<String, Object> createCandidateWithFile(String fileName, String fileBase64, String resumeText, String selectedTechnology, String jdId) 
    {
        System.debug(':: selectedTechnology :: ' + selectedTechnology);
        Map<String, Object> responseMap = new Map<String, Object>();
        
        if (String.isBlank(fileName) || String.isBlank(fileBase64)) 
        {
            throw new AuraHandledException('Resume file is required');
        }
        
        if (String.isBlank(resumeText) || resumeText.trim().length() < 30) 
        {
            throw new AuraHandledException('Could not read any text from the resume. If it is a scanned/image PDF, please upload a text-based PDF or DOCX.');
        }
        
        if (resumeText.length() > MAX_RESUME_TEXT)
        {
            resumeText = resumeText.substring(0, MAX_RESUME_TEXT);
        }
        
        // Validate the file that came from the browser (it is saved to Salesforce only after the LLM call succeeds)
        String ext = fileName.contains('.') ? fileName.substringAfterLast('.').toLowerCase() : '';
        if (ext != 'pdf' && ext != 'docx') 
        {
            throw new AuraHandledException('Unsupported file type. Please upload a PDF or DOCX file.');
        }
        
        Blob fileBlob = EncodingUtil.base64Decode(fileBase64);
        if (fileBlob.size() > MAX_FILE_BYTES) 
        {
            throw new AuraHandledException('Resume is too large. Please upload a file smaller than 2 MB.');
        }
        
        // Define regex pattern to find email address
        Pattern emailPattern = Pattern.compile('[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}');
        Matcher emailMatcher = emailPattern.matcher(resumeText);
        String extractedEmail = '';
        
        if (emailMatcher.find()) 
        {
            extractedEmail = emailMatcher.group(0);
        }
        
        System.debug('Extracted Email: ' + extractedEmail);
        
        Technology__c examDuration = [SELECT Id, Name, Number_Of_Questions__c FROM Technology__c WHERE Name = :selectedTechnology WITH USER_MODE LIMIT 1];
        
        Integer numQuestions = (examDuration.Number_Of_Questions__c != null) ? Integer.valueOf(examDuration.Number_Of_Questions__c) : 0;
        
        System.debug('jdId : ' + jdId);
        Job_Description__c jd = [SELECT Id, Name, Min_Experience__c, Max_Experience__c, Education__c, Mandatory_Skills__c, Bonus_Skills__c, Description__c
                                 FROM Job_Description__c WHERE Id = :jdId WITH USER_MODE LIMIT 1];
        
        // Format JD into a single text block
        String jobDescriptionText = formatJobDescription(jd);
        
        // Generate questions BEFORE DML (callout)
        List<String> questions = LLMQuestionService.generateQuestions(resumeText, numQuestions, jobDescriptionText);
        System.debug('questions generated: ' + questions);
        
        // NOW do DML operations AFTER all callouts are complete
        
        // Save the resume file into Salesforce now (after the LLM callout, so no "uncommitted work pending" error)
        String fileTitle = fileName.substringBeforeLast('.');
        if (fileTitle.length() > 240)
        {
            fileTitle = fileTitle.substring(0, 240);
        }
        ContentVersion newCv = new ContentVersion(Title = fileTitle, PathOnClient = fileName, VersionData = fileBlob);
        insert as user newCv;
        Id fileId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :newCv.Id WITH USER_MODE LIMIT 1].ContentDocumentId;
        
        Candidate__c candidate;
        List<Candidate__c> existingCandidates = [SELECT Id, Name FROM Candidate__c WHERE Candidate_Email__c = :extractedEmail WITH USER_MODE LIMIT 1];
        
        if (!existingCandidates.isEmpty()) 
        {
            candidate = existingCandidates[0];
            System.debug('Existing candidate found: ' + candidate.Id);
            
            // Delete old resume(s)
            List<ContentDocumentLink> oldLinks = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :candidate.Id WITH USER_MODE];
            
            if (!oldLinks.isEmpty()) 
            {
                List<Id> docIdsToDelete = new List<Id>();
                for (ContentDocumentLink link : oldLinks) 
                {
                    docIdsToDelete.add(link.ContentDocumentId);
                }
                // Delete ContentDocument (which cascades to its ContentVersions)
                delete as user [SELECT Id FROM ContentDocument WHERE Id IN :docIdsToDelete WITH USER_MODE];
                System.debug('Deleted old resumes for candidate.');
            }
            
            // Link the new resume file
            ContentDocumentLink newLink = new ContentDocumentLink(
                ContentDocumentId = fileId,
                LinkedEntityId = candidate.Id,
                ShareType = 'V',
                Visibility = 'AllUsers'
            );
            insert as user newLink;
            
            // Update resume file name + text
            candidate.Resume_File_Name__c = fileName;
            candidate.Resume_Text__c = resumeText;
            update as user candidate;
        } 
        else 
        {
            candidate = new Candidate__c(Candidate_Email__c = extractedEmail, Resume_File_Name__c = fileName, Technology_Name__c = selectedTechnology, 
                                         Job_Description__c = jdId, Resume_Text__c = resumeText);
            insert as user candidate;
            
            ContentDocumentLink cdl = new ContentDocumentLink(ContentDocumentId = fileId, LinkedEntityId = candidate.Id, ShareType = 'V', Visibility = 'AllUsers');
            insert as user cdl;
        }
        
        System.debug('candidateId: ' + candidate.Id);
        
        // Automatically save questions with empty answers
        saveGeneratedQuestions(candidate.Id, questions);
        
        responseMap.put('status', 'success');
        responseMap.put('candidateId', candidate.Id);
        responseMap.put('message', 'Resume uploaded and ' + questions.size() + ' questions saved successfully');
        
        return responseMap;
    }
    
    public static String formatJobDescription(Job_Description__c jd) 
    {
        List<String> jdParts = new List<String>();
        
        if (String.isNotBlank(jd.Name)) 
        {
            jdParts.add('Role: ' + jd.Name);
        }
        
        if (jd.Min_Experience__c != null) 
        {
            jdParts.add('Minimum Experience: ' + jd.Min_Experience__c + ' years');
        }
        
        if (jd.Max_Experience__c != null) 
        {
            jdParts.add('Maximum Experience: ' + jd.Max_Experience__c + ' years');
        }
        
        if (String.isNotBlank(jd.Education__c)) 
        {
            jdParts.add('Education Required: ' + jd.Education__c);
        }
        
        if (String.isNotBlank(jd.Mandatory_Skills__c)) 
        {
            jdParts.add('\nMandatory Skills:\n' + jd.Mandatory_Skills__c);
        }
        
        if (String.isNotBlank(jd.Bonus_Skills__c)) 
        {
            jdParts.add('\nBonus Skills:\n' + jd.Bonus_Skills__c);
        }
        
        if (String.isNotBlank(jd.Description__c)) 
        {
            jdParts.add('\nJob Description:\n' + jd.Description__c);
        }
        
        return String.join(jdParts, '\n');
    }
    
    // Helper method to save generated questions automatically
    private static void saveGeneratedQuestions(Id candidateId, List<String> questions) 
    {
        System.debug('@#@ candidateId : ' + candidateId);
        System.debug('@#@ questions : ' + questions);
        
        if (candidateId == null || questions == null || questions.isEmpty()) 
        {
            return;
        }
        
        List<Question_Answer__c> records = new List<Question_Answer__c>();
        for (String question : questions) 
        {
            records.add(new Question_Answer__c(Candidate__c = candidateId,Question__c  = question,Answer__c    = ''));
        }
        
        System.debug('@#@ records : ' + records.size());
        
        if (!records.isEmpty()) 
        {
            insert as user records;
            System.debug('Saved ' + records.size() + ' questions to Question_Answer__c');
        }
    }
    
    @AuraEnabled
    public static Map<String,Object> sendEmailToCandidate(Id candidateId) 
    {
        List<Candidate__c> detailCandidates = [SELECT Id, Name,Candidate_Email__c, Job_Description__r.Recruiter_Name__r.Email FROM Candidate__c WHERE Id = :candidateId WITH USER_MODE LIMIT 1];
        
        Map<String, Object> responseMap = new Map<String, Object>();
        if(!detailCandidates.isEmpty())
        {
            sendVerificationCode(detailCandidates[0].Candidate_Email__c, detailCandidates[0].Job_Description__r.Recruiter_Name__r.Email);
            
            responseMap.put('status', 'success');
            responseMap.put('message', 'Email successfully sent to the candidate on email id : ' + detailCandidates[0].Candidate_Email__c);
            
            return responseMap;
        }
        
        responseMap.put('status', 'failure');
        responseMap.put('message', 'No candidate found.');
        
        return responseMap;
    }
    
    @AuraEnabled
    public static Map<String, Object> reGenerateQuestions(Id candidateId)
    {
        Map<String, Object> responseMap = new Map<String, Object>();
        
        try
        {
            Candidate__c candidate = [SELECT Id, Candidate_Email__c, Resume_File_Name__c, Resume_Text__c, Technology_Name__c, Job_Description__c,
                                      Test_Status__c, Exam_Start_Time__c,
                                      Job_Description__r.Technology__r.Name, Job_Description__r.Technology__r.Number_Of_Questions__c
                                      FROM Candidate__c WHERE Id = :candidateId WITH USER_MODE LIMIT 1];

            if (candidate.Test_Status__c != 'Not Started')
            {
                throw new AuraHandledException('Cannot regenerate questions because the exam has already been submitted or evaluated.');
            }
            if (candidate.Exam_Start_Time__c != null)
            {
                throw new AuraHandledException('Cannot regenerate questions because the candidate has already started the exam.');
            }

            List<Question_Answer__c> existingQuestions = [
                SELECT Id, Is_Answered__c, Answer__c
                FROM Question_Answer__c
                WHERE Candidate__c = :candidateId
                WITH USER_MODE
            ];
            for (Question_Answer__c qa : existingQuestions)
            {
                if (qa.Is_Answered__c == true || String.isNotBlank(qa.Answer__c))
                {
                    throw new AuraHandledException('Cannot regenerate questions because one or more questions have already been answered.');
                }
            }
            
            // Resume text is stored at upload time (extraction now happens in the browser)
            if (String.isBlank(candidate.Resume_Text__c))
            {
                throw new AuraHandledException('No stored resume text for this candidate. Please re-upload the resume.');
            }
            
            Job_Description__c jd = [SELECT Id, Name, Min_Experience__c, Max_Experience__c, Education__c, Mandatory_Skills__c, Bonus_Skills__c, Description__c
                                     FROM Job_Description__c
                                     WHERE Id = :candidate.Job_Description__c
                                     WITH USER_MODE
                                     LIMIT 1];
            
            // Determine number of questions from Technology
            Integer numQuestions = (candidate.Job_Description__r.Technology__r.Number_Of_Questions__c != null)
                ? Integer.valueOf(candidate.Job_Description__r.Technology__r.Number_Of_Questions__c)
                : 10;
            
            // Format JD and generate new questions (callout BEFORE DML)
            String jobDescriptionText = formatJobDescription(jd);
            List<String> newQuestions = LLMQuestionService.generateQuestions(candidate.Resume_Text__c, numQuestions, jobDescriptionText);

            if (!existingQuestions.isEmpty())
            {
                delete as user existingQuestions;
            }
            saveGeneratedQuestions(candidateId, newQuestions);
            
            responseMap.put('status', 'success');
            responseMap.put('message', newQuestions.size() + ' questions re-generated successfully.');
        }
        catch (Exception e)
        {
            ErrorLogService.log('ProcessResumeController', 'reGenerateQuestions', e, candidateId);
            System.debug('reGenerateQuestions Error: ' + e.getMessage());
            if (e instanceof AuraHandledException) 
            {
                throw e;
            }
            
            throw new AuraHandledException('Error re-generating questions: ' + e.getMessage());
        }
        
        return responseMap;
    }
}