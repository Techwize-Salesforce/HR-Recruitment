public without sharing class ResumeQnAService 
{
    // Resume_Generate_QnA
    // Resume_To_Generate_Que_And_Ans
    // Resume_Generate_Q_A
    
    // NOTE: the old commented block with hardcoded PDF.co constants was removed
    // (it contained a real API key). Keep keys in a protected custom setting instead.
    
    @AuraEnabled(cacheable=true)
    public static List<Technology__C> getTechnologyNames() 
    {
        List<Technology__C> techList = [SELECT Id, Name FROM Technology__C];
        return techList;
    }
    
    @AuraEnabled(cacheable=true)
    public static List<Job_Description__c> getJobDescriptions() 
    {
        List<Job_Description__c> jdList = [SELECT Id, Name, Technology__c FROM Job_Description__c];
        System.debug(':: jdList :: ' + jdList);
        return jdList;
    }
    
    // CHANGED: added Link_Expiry_Time__c to the query + 24-hour link expiry check
    @AuraEnabled
    public static string getVerificationCode(String email)
    {
        try 
        {
            List<Candidate__c> lstCandidate = [SELECT Verification_Code__c, Test_Status__c, Link_Expiry_Time__c FROM Candidate__c WHERE Candidate_Email__c = :email];
            
            if (lstCandidate.isEmpty()) 
            {
                return 'No candidate found with this email. Please contact recruiter.';
            }
            Candidate__c candidate = lstCandidate[0];
            
            // NEW: 24-hour link expiry check
            if (candidate.Link_Expiry_Time__c != null && System.now() > candidate.Link_Expiry_Time__c)
            {
                return 'Your exam link has expired. Please contact recruiter.';
            }
            
            if(candidate.Test_Status__c != 'Not Started') 
            {
                return 'You have already attempted this exam before.';
            } 
            else 
            {
                if(candidate != null) 
                {
                    if(candidate.Verification_Code__c != null) 
                    {
                        return candidate.Verification_Code__c;
                    } 
                    else 
                    {
                        return 'Verification code not exist, contact HR.';
                    }
                } 
                else 
                {
                    return 'Please enter valid email address.';
                }
            }
        } 
        catch (Exception e) 
        {
            throw new AuraHandledException(e.getMessage());
        }
    }
    
    public static String sendVerificationCode(String canEmail, String recEmail) 
    {
        try 
        {
            List<Candidate__c> candidates = [SELECT Id, Candidate_Email__c FROM Candidate__c WHERE Candidate_Email__c = :canEmail LIMIT 1];
            
            if (candidates.isEmpty()) 
            {
                //throw new AuraHandledException('No candidate found with this email. Please contact recruiter.');
                return 'No candidate found with this email. Please contact recruiter.';
            }
            
            system.debug('@#@ test 123.');
            
            Candidate__c candidate = candidates[0];
            
            // Generate 6-digit random code
            Integer randomInt = Math.abs(Crypto.getRandomInteger());
            Integer positiveCode = Math.mod(randomInt, 1000000);
            String code = String.valueOf(positiveCode).leftPad(6, '0');
            
            // Save the code temporarily on candidate record
            candidate.Verification_Code__c = code;
            candidate.Link_Expiry_Time__c = System.now().addHours(24);   // NEW: link valid for 24 hours
            update candidate;
            
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            ////mail.setToAddresses(new String[] { canEmail, recEmail });
            mail.setToAddresses(new String[] { canEmail });
            mail.setCCAddresses(new String[] { recEmail });
            
            // Set a static from address (OWEA)
            mail.setOrgWideEmailAddressId([SELECT Id FROM OrgWideEmailAddress WHERE Address = 'rohan@techwize.com' LIMIT 1].Id);
            
            mail.setSubject('Next Step: Complete Your Screening Exam');
            String examLink = 'https://orgfarm-77d2959080-dev-ed.develop.my.site.com/shortlistingexam';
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
            System.debug('Error sending verification: ' + e.getMessage());
            throw new AuraHandledException('Failed to send verification code: ' + e.getMessage());
        }
    }
    
    // =====================================================================
    // OLD METHOD (commented out) - needs PDF.co / Gemini
    // =====================================================================
    
    // 1. Create Candidate record + link file + generate and save questions
    /*
    @AuraEnabled
    public static Map<String, Object> createCandidateWithFile(Id fileId, String selectedTechnology, String jdId) 
    {
        System.debug(':: selectedTechnology :: ' + selectedTechnology);
        Map<String, Object> responseMap = new Map<String, Object>();
        
        if (fileId == null) 
        {
            throw new AuraHandledException('File Id is required');
        }
        
        // Get file details BEFORE any DML operations
        ContentVersion cv = [SELECT Id, Title, FileExtension, VersionData, ContentSize FROM ContentVersion 
                             WHERE ContentDocumentId = :fileId ORDER BY CreatedDate DESC LIMIT 1];
        
        Blob fileBlob = cv.VersionData;
        String fileExtension = cv.FileExtension.toLowerCase();
        String fileName = cv.Title + '.' + fileExtension;
        Integer fileSize = Integer.valueOf(cv.ContentSize);
        String resumeText;
        
        System.debug('fileExtension: ' + fileExtension);
        System.debug('fileName: ' + fileName);
        System.debug('fileSize: ' + fileSize);
        
        // Upload file to PDF.co and get URL (BEFORE DML)
        String uploadedFileUrl = uploadFileToPdfCo(fileBlob, fileName, fileSize);
        System.debug('uploadedFileUrl: ' + uploadedFileUrl);
        
        // Extract text based on file type (BEFORE DML)
        if (fileExtension == 'pdf') 
        {
            resumeText = extractTextFromPDF(uploadedFileUrl);
        } 
        else if (fileExtension == 'doc' || fileExtension == 'docx') 
        {
            resumeText = extractTextFromWord(uploadedFileUrl);
        } 
        else 
        {
            throw new AuraHandledException('Unsupported file type. Please upload PDF or DOC/DOCX files.');
        }
        
        System.debug('resumeText extracted: ' + (resumeText != null ? resumeText.length() + ' characters' : 'null'));
        System.debug('resumeText : ' + resumeText);
        
        if (String.isBlank(resumeText)) 
        {
            throw new AuraHandledException('Failed to extract text from the uploaded file.');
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
        
        Technology__c examDuration = [SELECT Id, Name, Number_Of_Questions__c FROM Technology__c WHERE Name = :selectedTechnology LIMIT 1];
        
        Integer numQuestions = (examDuration.Number_Of_Questions__c != null) ? Integer.valueOf(examDuration.Number_Of_Questions__c) : 0;
        
        System.debug('jdId : ' + jdId);
        Job_Description__c jd = [SELECT Id, Name, Min_Experience__c, Max_Experience__c, Education__c, Mandatory_Skills__c, Bonus_Skills__c, Description__c
                                 FROM Job_Description__c WHERE Id = :jdId LIMIT 1];
        
        // Format JD into a single text block
        String jobDescriptionText = formatJobDescription(jd);
        
        // Generate questions BEFORE DML
        // List<String> questions = generateQuestionsFromText(resumeText, numQuestions, jobDescriptionText);
        List<String> questions = GeminiQuestionService.generateQuestions(resumeText, numQuestions, jobDescriptionText);
        System.debug('questions generated: ' + questions);
        
        // NOW do DML operations AFTER all callouts are complete
        Candidate__c candidate;
        List<Candidate__c> existingCandidates = [SELECT Id, Name FROM Candidate__c WHERE Candidate_Email__c = :extractedEmail LIMIT 1];
        
        if (!existingCandidates.isEmpty()) 
        {
            candidate = existingCandidates[0];
            System.debug('Existing candidate found: ' + candidate.Id);
            
            // Delete old resume(s)
            List<ContentDocumentLink> oldLinks = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :candidate.Id];
            
            if (!oldLinks.isEmpty()) 
            {
                List<Id> docIdsToDelete = new List<Id>();
                for (ContentDocumentLink link : oldLinks) 
                {
                    docIdsToDelete.add(link.ContentDocumentId);
                }
                // Delete ContentDocument (which cascades to its ContentVersions)
                delete [SELECT Id FROM ContentDocument WHERE Id IN :docIdsToDelete];
                System.debug('Deleted old resumes for candidate.');
            }
            
            // Link the new resume file
            ContentDocumentLink newLink = new ContentDocumentLink(
                ContentDocumentId = fileId,
                LinkedEntityId = candidate.Id,
                ShareType = 'V',
                Visibility = 'AllUsers'
            );
            insert newLink;
            
            // Update resume file name and reset exam timer
            candidate.Resume_File_Name__c = fileName;
            candidate.Exam_Start_Time__c = null;   // NEW: fresh timer for re-uploaded candidate
            update candidate;
        } 
        else 
        {
            candidate = new Candidate__c(Candidate_Email__c = extractedEmail, Resume_File_Name__c = fileName, Technology_Name__c = selectedTechnology, Job_Description__c = jdId);
            insert candidate;
            
            ContentDocumentLink cdl = new ContentDocumentLink(ContentDocumentId = fileId, LinkedEntityId = candidate.Id, ShareType = 'V', Visibility = 'AllUsers');
            insert cdl;
        }
        
        System.debug('candidateId: ' + candidate.Id);
        
        // Automatically save questions with empty answers
        saveGeneratedQuestions(candidate.Id, questions);
        
        responseMap.put('status', 'success');
        responseMap.put('candidateId', candidate.Id);
        responseMap.put('message', 'Resume uploaded and ' + questions.size() + ' questions saved successfully');
        
        return responseMap;
    }
    */
    
    // DUMMY (replaces the commented-out method above)
    @AuraEnabled
    public static Map<String, Object> createCandidateWithFile(Id fileId, String selectedTechnology, String jdId) 
    {
        return null;
    }
    
    private static String formatJobDescription(Job_Description__c jd) 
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
        
        List<Candidate__c> detailCandidates = [SELECT Id, Name,Candidate_Email__c, Job_Description__r.Recruiter_Name__r.Email FROM Candidate__c WHERE Id = :candidateId LIMIT 1];
        
        List<Question_Answer__c> records = new List<Question_Answer__c>();
        for (String question : questions) 
        {
            records.add(new Question_Answer__c(Candidate__c = candidateId,Question__c  = question,Answer__c    = ''));
        }
        
        System.debug('@#@ records : ' + records.size());
        
        if (!records.isEmpty()) 
        {
            insert records;
            System.debug('Saved ' + records.size() + ' questions to Question_Answer__c');
            
            ////sendVerificationCode(detailCandidates[0].Candidate_Email__c, detailCandidates[0].Job_Description__r.Recruiter_Name__r.Email);
        }
    }
    
    @AuraEnabled
    public static Map<String,Object> sendEmailToCandidate(Id candidateId) 
    {
        List<Candidate__c> detailCandidates = [SELECT Id, Name,Candidate_Email__c, Job_Description__r.Recruiter_Name__r.Email FROM Candidate__c WHERE Id = :candidateId LIMIT 1];
        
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
    
    // =====================================================================
    // OLD METHOD (commented out) - needs PDF.co
    // =====================================================================
    
    // Upload file to PDF.co using presigned URL
    /*
    public static String uploadFileToPdfCo(Blob fileBlob, String fileName, Integer fileSize) 
    {
        try 
        {
            HRRecruitment__PDFCOConfiguration__c pdfcs = HRRecruitment__PDFCOConfiguration__c.getInstance();
            // Step 1: Get presigned URL (GET request with query parameters)
            
            //String endpoint = PDFCO_GET_PRESIGNED_URL + '?name=' + EncodingUtil.urlEncode(fileName, 'UTF-8');
            String endpoint = pdfcs.HRRecruitment__PDFCO_GET_PRESIGNED_URL__c + '?name=' + EncodingUtil.urlEncode(fileName, 'UTF-8');
            
            HttpRequest req = new HttpRequest();
            req.setEndpoint(endpoint);
            req.setMethod('GET');
            //req.setHeader('x-api-key', PDFCO_API_KEY);
            req.setHeader('x-api-key', pdfcs.HRRecruitment__PDFCO_API_KEY__c);
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            System.debug('Presigned URL Response Status: ' + res.getStatusCode());
            System.debug('Presigned URL Response Body: ' + res.getBody());
            
            if (res.getStatusCode() == 200) 
            {
                Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                Boolean error = (Boolean) responseMap.get('error');
                
                if (error == false) 
                {
                    String presignedUrl = (String) responseMap.get('presignedUrl');
                    String fileUrl = (String) responseMap.get('url');
                    
                    // Step 2: Upload file to presigned URL
                    HttpRequest uploadReq = new HttpRequest();
                    uploadReq.setEndpoint(presignedUrl);
                    uploadReq.setMethod('PUT');
                    uploadReq.setHeader('Content-Type', 'application/octet-stream');
                    uploadReq.setBodyAsBlob(fileBlob);
                    uploadReq.setTimeout(120000);
                    
                    Http uploadHttp = new Http();
                    HttpResponse uploadRes = uploadHttp.send(uploadReq);
                    
                    System.debug('Upload Response Status: ' + uploadRes.getStatusCode());
                    
                    if (uploadRes.getStatusCode() == 200) 
                    {
                        return fileUrl;
                    } 
                    else 
                    {
                        throw new AuraHandledException('Failed to upload file with status: ' + uploadRes.getStatusCode());
                    }
                } 
                else 
                {
                    String errorMessage = (String) responseMap.get('message');
                    throw new AuraHandledException('PDF.co API Error: ' + errorMessage);
                }
            } 
            else 
            {
                throw new AuraHandledException('Failed to get presigned URL with status: ' + res.getStatusCode());
            }
        } 
        catch (Exception e) 
        {
            System.debug('Error uploading file: ' + e.getMessage());
            throw new AuraHandledException('Error uploading file: ' + e.getMessage());
        }
    }
    */
    
    // DUMMY
    public static String uploadFileToPdfCo(Blob fileBlob, String fileName, Integer fileSize) 
    {
        return null;
    }
    
    // Extract text from PDF using PDF.co API
    /*
    public static String extractTextFromPDF(String pdfUrl) 
    {
        try 
        {
            // Prepare request body
            Map<String, Object> requestBody = new Map<String, Object>();
            requestBody.put('url', pdfUrl);
            requestBody.put('inline', true);
            requestBody.put('async', false);
            
            HRRecruitment__PDFCOConfiguration__c pdfcs = HRRecruitment__PDFCOConfiguration__c.getInstance();
            
            String jsonBody = JSON.serialize(requestBody);
            
            // Make HTTP callout to PDF.co
            HttpRequest req = new HttpRequest();
            //req.setEndpoint(PDFCO_PDF_TO_TEXT_URL);
            req.setEndpoint(pdfcs.HRRecruitment__PDFCO_PDF_TO_TEXT_URL__c);
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            //req.setHeader('x-api-key', PDFCO_API_KEY);
            req.setHeader('x-api-key', pdfcs.HRRecruitment__PDFCO_API_KEY__c);
            req.setBody(jsonBody);
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            System.debug('PDF.co PDF to Text Response Status: ' + res.getStatusCode());
            System.debug('PDF.co PDF to Text Response Body: ' + res.getBody());
            
            if (res.getStatusCode() == 200) 
            {
                Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                Boolean error = (Boolean) responseMap.get('error');
                
                System.debug('Response Map Keys: ' + responseMap.keySet());
                System.debug('Error flag: ' + error);
                
                if (error == false) 
                {
                    // Check if text is inline in the response body
                    String bodyText = (String) responseMap.get('body');
                    if (String.isNotBlank(bodyText)) 
                    {
                        System.debug('Text extracted inline from response');
                        return bodyText;
                    }
                    
                    // Otherwise, get the URL to download text
                    String textFileUrl = (String) responseMap.get('url');
                    if (String.isNotBlank(textFileUrl)) 
                    {
                        System.debug('Downloading text from URL: ' + textFileUrl);
                        return downloadTextFromUrl(textFileUrl);
                    } 
                    else 
                    {
                        throw new AuraHandledException('No text content or URL returned from PDF.co');
                    }
                } 
                else 
                {
                    String errorMessage = (String) responseMap.get('message');
                    throw new AuraHandledException('PDF.co API Error: ' + errorMessage);
                }
            } 
            else 
            {
                throw new AuraHandledException('PDF.co API request failed with status: ' + res.getStatusCode());
            }
        } 
        catch (Exception e) 
        {
            System.debug('Error extracting text from PDF: ' + e.getMessage());
            throw new AuraHandledException('Error extracting text from PDF: ' + e.getMessage());
        }
    }
    */
    
    // DUMMY
    public static String extractTextFromPDF(String pdfUrl) 
    {
        return null;
    }
    
    // Extract text from Word document using PDF.co API (DOC -> PDF -> Text)
    /*
    public static String extractTextFromWord(String docUrl) 
    {
        try 
        {
            // Step 1: Convert DOC/DOCX to PDF
            Map<String, Object> requestBody = new Map<String, Object>();
            requestBody.put('url', docUrl);
            requestBody.put('async', false);
            HRRecruitment__PDFCOConfiguration__c pdfcs = HRRecruitment__PDFCOConfiguration__c.getInstance();
            
            String jsonBody = JSON.serialize(requestBody);
            
            HttpRequest req = new HttpRequest();
            //req.setEndpoint(PDFCO_DOC_TO_PDF_URL);
            req.setEndpoint(pdfcs.HRRecruitment__PDFCO_DOC_TO_PDF_URL__c);
            req.setMethod('POST');
            req.setHeader('Content-Type', 'application/json');
            //req.setHeader('x-api-key', PDFCO_API_KEY);
            req.setHeader('x-api-key', pdfcs.HRRecruitment__PDFCO_API_KEY__c);
            req.setBody(jsonBody);
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            System.debug('PDF.co DOC to PDF Response Status: ' + res.getStatusCode());
            System.debug('PDF.co DOC to PDF Response Body: ' + res.getBody());
            
            if (res.getStatusCode() == 200) 
            {
                Map<String, Object> responseMap = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                Boolean error = (Boolean) responseMap.get('error');
                
                if (error == false) 
                {
                    String pdfUrl = (String) responseMap.get('url');
                    
                    if (String.isNotBlank(pdfUrl)) 
                    {
                        // Step 2: Convert PDF to Text
                        return extractTextFromPDF(pdfUrl);
                    } 
                    else 
                    {
                        throw new AuraHandledException('No PDF URL returned from DOC conversion');
                    }
                } 
                else 
                {
                    String errorMessage = (String) responseMap.get('message');
                    throw new AuraHandledException('PDF.co API Error: ' + errorMessage);
                }
            } 
            else 
            {
                throw new AuraHandledException('PDF.co API request failed with status: ' + res.getStatusCode());
            }
        } 
        catch (Exception e) 
        {
            System.debug('Error extracting text from Word: ' + e.getMessage());
            throw new AuraHandledException('Error extracting text from Word: ' + e.getMessage());
        }
    }
    */
    
    // DUMMY
    public static String extractTextFromWord(String docUrl) 
    {
        return null;
    }
    
    // Helper: Download text content from URL
    /*
    private static String downloadTextFromUrl(String textUrl) 
    {
        try 
        {
            HttpRequest req = new HttpRequest();
            req.setEndpoint(textUrl);
            req.setMethod('GET');
            req.setTimeout(120000);
            
            Http http = new Http();
            HttpResponse res = http.send(req);
            
            System.debug('Download Text Response Status: ' + res.getStatusCode());
            
            if (res.getStatusCode() == 200) 
            {
                return res.getBody();
            } 
            else 
            {
                throw new AuraHandledException('Failed to download text file with status: ' + res.getStatusCode());
            }
        } 
        catch (Exception e) 
        {
            System.debug('Error downloading text: ' + e.getMessage());
            throw new AuraHandledException('Error downloading text: ' + e.getMessage());
        }
    }
    */
    
    // DUMMY
    private static String downloadTextFromUrl(String textUrl) 
    {
        return null;
    }
    
    // =====================================================================
    // OLD METHOD (commented out) - needs Einstein / ConnectApi
    // =====================================================================
    
    // 2. Generate questions from resume content
    /*
    private static List<String> generateQuestionsFromText(String resumeText, Integer numQuestions, String jobDescriptionText) 
    {
        if (String.isBlank(resumeText)) 
        {
            throw new AuraHandledException('Resume text is required');
        }
        
        System.debug(':: ========= resumeText :: ' + resumeText);
        System.debug(':: ========= numQuestions :: ' + numQuestions);
        
        HRRecruitment__PDFCOConfiguration__c pdfcs = HRRecruitment__PDFCOConfiguration__c.getInstance();
        
        Map<String, ConnectApi.WrappedValue> inputParams = new Map<String, ConnectApi.WrappedValue>();
        ConnectApi.WrappedValue resumeWrapped = new ConnectApi.WrappedValue();
        resumeWrapped.value = resumeText;
        inputParams.put('Input:resumeText', resumeWrapped);
        
        ConnectApi.WrappedValue numQuestionsWrapped = new ConnectApi.WrappedValue();
        numQuestionsWrapped.value = numQuestions;
        inputParams.put('Input:numQuestions', numQuestionsWrapped);
        
        ConnectApi.WrappedValue jdWrapped = new ConnectApi.WrappedValue();
        jdWrapped.value = jobDescriptionText;
        inputParams.put('Input:jobDescriptionText', jdWrapped);
        
        ConnectApi.EinsteinPromptTemplateGenerationsInput execInput =
            new ConnectApi.EinsteinPromptTemplateGenerationsInput();
        execInput.isPreview = false;
        execInput.inputParams = inputParams;
        execInput.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
        execInput.additionalConfig.temperature = 0.2;
        
        //ConnectApi.EinsteinPromptTemplateGenerationsRepresentation gens = ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(PROMPT_TEMPLATE_DEVNAME, execInput);
        
        ConnectApi.EinsteinPromptTemplateGenerationsRepresentation gens =
            ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(pdfcs.HRRecruitment__PROMPT_TEMPLATE_DEV_NAME__c, execInput);
        
        if (gens == null || gens.generations == null || gens.generations.isEmpty()) 
        {
            throw new AuraHandledException('No response from AI service.');
        }
        
        String responseText = gens.generations[0].text;
        responseText = responseText.replaceAll('[\\u00A0]', ' ').trim();
        
        Integer startIdx = responseText.indexOf('{');
        Integer endIdx = responseText.lastIndexOf('}');
        if (startIdx >= 0 && endIdx > startIdx) 
        {
            responseText = responseText.substring(startIdx, endIdx + 1);
        }
        
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(responseText);
        
        system.debug('@#@ root : ' + root);
        
        List<Object> questions = (List<Object>) root.get('questions');
        
        List<String> results = new List<String>();
        Integer i = 0;
        if (questions != null) 
        {
            for (Object qo : questions) 
            {
                if (i >= 10) break;
                if (qo instanceof Map<String, Object>) 
                {
                    String qtext = (String)((Map<String, Object>) qo).get('question');
                    if (!String.isBlank(qtext)) 
                    {
                        results.add(qtext);
                    }
                }
                i++;
            }
        }
        
        system.debug('@#@ results.size() : ' + results.size());
        system.debug('@#@ results : ' + results);
        
        if (results.isEmpty()) {
            String aiMessage = (String) root.get('message');
            throw new AuraHandledException(
                'AI_MISMATCH::' + (String.isNotBlank(aiMessage) 
                                   ? aiMessage 
                                   : 'Resume does not match the selected Job Description. Please verify and try again.')
            );
        }
        
        return results;
    }
    */
    
    // DUMMY
    private static List<String> generateQuestionsFromText(String resumeText, Integer numQuestions, String jobDescriptionText) 
    {
        return null;
    }
    
    //*New Method is added
    /*
    @AuraEnabled
    public static Map<String, Object> reGenerateQuestions(Id candidateId)
    {
        Map<String, Object> responseMap = new Map<String, Object>();
        
        try
        {
            
            Candidate__c candidate = [SELECT Id, Candidate_Email__c, Resume_File_Name__c, Technology_Name__c, Job_Description__c, Job_Description__r.Technology__r.Name,
                                      Job_Description__r.Technology__r.Number_Of_Questions__c
                                      FROM Candidate__c WHERE Id = :candidateId LIMIT 1];
            
            
            Job_Description__c jd = [SELECT Id, Name, Min_Experience__c, Max_Experience__c, Education__c, Mandatory_Skills__c, Bonus_Skills__c, Description__c
                                     FROM Job_Description__c
                                     WHERE Id = :candidate.Job_Description__c
                                     LIMIT 1];
            
            
            List<ContentDocumentLink> cdlList = [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :candidateId
                                                 ORDER BY SystemModstamp DESC LIMIT 1];
            
            if (cdlList.isEmpty())
            {
                throw new AuraHandledException('No resume file found for this candidate.');
            }
            
            ContentVersion cv = [SELECT Id, Title, FileExtension, VersionData, ContentSize
                                 FROM ContentVersion WHERE ContentDocumentId = :cdlList[0].ContentDocumentId ORDER BY CreatedDate DESC LIMIT 1];
            
            Blob fileBlob      = cv.VersionData;
            String fileExt     = cv.FileExtension.toLowerCase();
            String fileName    = cv.Title + '.' + fileExt;
            Integer fileSize   = Integer.valueOf(cv.ContentSize);
            
            // Upload resume to PDF.co and extract text (callouts BEFORE DML)
            String uploadedFileUrl = uploadFileToPdfCo(fileBlob, fileName, fileSize);
            
            String resumeText;
            if (fileExt == 'pdf')
            {
                resumeText = extractTextFromPDF(uploadedFileUrl);
            }
            else if (fileExt == 'doc' || fileExt == 'docx')
            {
                resumeText = extractTextFromWord(uploadedFileUrl);
            }
            else
            {
                throw new AuraHandledException('Unsupported file type: ' + fileExt);
            }
            
            if (String.isBlank(resumeText))
            {
                throw new AuraHandledException('Failed to extract text from the resume file.');
            }
            
            // Determine number of questions from Technology
            Integer numQuestions = (candidate.Job_Description__r.Technology__r.Number_Of_Questions__c != null)
                ? Integer.valueOf(candidate.Job_Description__r.Technology__r.Number_Of_Questions__c)
                : 10;
            
            // Format JD and generate new questions (callout BEFORE DML)
            String jobDescriptionText = formatJobDescription(jd);
            List<String> newQuestions = generateQuestionsFromText(resumeText, numQuestions, jobDescriptionText);
            
            saveGeneratedQuestions(candidateId, newQuestions);
            
            responseMap.put('status', 'success');
            responseMap.put('message', newQuestions.size() + ' questions re-generated successfully.');
        }
        catch (Exception e)
        {
            System.debug('reGenerateQuestions Error: ' + e.getMessage());
           // throw new AuraHandledException('Error re-generating questions: ' + e.getMessage());
           // 
            if (e instanceof AuraHandledException) 
            {
                throw e;
            }
            
            throw new AuraHandledException('Error re-generating questions: ' + e.getMessage());
        }
        
        return responseMap;
    }
    */
    
    // DUMMY
    @AuraEnabled
    public static Map<String, Object> reGenerateQuestions(Id candidateId)
    {
        return null;
    }
    
    // =====================================================================
    // EXAM FLOW (unchanged, except getCandidateDetails)
    // =====================================================================
    
    @AuraEnabled
    public static void saveQnA(String candidateId, String technology, String answersList, String recruiterEmail) 
    {
        try {
            List<QuestionsAnswerWrapper> responseWrapper = (List<QuestionsAnswerWrapper>) JSON.deserialize(answersList, List<QuestionsAnswerWrapper>.class);
            if(responseWrapper.size() > 0) 
            {
                List<Question_Answer__c> qAnsToUpdate = new List<Question_Answer__c>();
                for (QuestionsAnswerWrapper ele : responseWrapper) 
                {
                    Question_Answer__c qA = new Question_Answer__c(
                        Id = ele.id,
                        Question__c = ele.question,
                        Answer__c = ele.answer,
                        Is_Answered__c = (String.isNotBlank(ele.answer) ? true : false)
                    );
                    qAnsToUpdate.add(qA);
                }
                if(!qAnsToUpdate.isEmpty()) 
                {
                    update qAnsToUpdate;
                }
                
                Candidate__c cand = new Candidate__c(Id = candidateId, Test_Status__c = 'Submitted');
                update cand;
                
                Candidate__c candidate = [SELECT Id, Name, Candidate_Email__c FROM Candidate__c WHERE Id = :candidateId LIMIT 1];
                sendEmailToRecruiter(candidate, technology, responseWrapper, recruiterEmail);
            }
        } 
        catch (Exception e) 
        {
            throw new AuraHandledException(e.getMessage());
        }
    }
    
    private static void sendEmailToRecruiter(Candidate__c candidate, String technology, List<QuestionsAnswerWrapper> answers, String recruiterEmail) {
        try {
            Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
            mail.setToAddresses(new String[] { recruiterEmail });
            mail.setSubject('Exam Submitted - ' + candidate.Name + ' (' + technology + ')');
            
            // Build email body
            String emailBody = '<html><body style="font-family: Arial, sans-serif; color: #333;">';
            emailBody += '<div style="max-width: 700px; margin: 0 auto; padding: 20px; border: 1px solid #ddd; border-radius: 8px;">';
            
            // Header
            emailBody += '<h2 style="color: #0070d2; border-bottom: 2px solid #0070d2; padding-bottom: 10px;">Exam Submission Notification</h2>';
            
            // Candidate Information
            emailBody += '<div style="background-color: #f4f6f9; padding: 15px; border-radius: 5px; margin: 20px 0;">';
            emailBody += '<h3 style="margin-top: 0; color: #0070d2;">Candidate Details</h3>';
            emailBody += '<table style="width: 100%; border-collapse: collapse;">';
            emailBody += '<tr><td style="padding: 8px 0; font-weight: bold; width: 150px;">Name:</td><td>' + candidate.Name + '</td></tr>';
            emailBody += '<tr><td style="padding: 8px 0; font-weight: bold;">Email:</td><td>' + (String.isNotBlank(candidate.Candidate_Email__c) ? candidate.Candidate_Email__c : 'N/A') + '</td></tr>';
            emailBody += '<tr><td style="padding: 8px 0; font-weight: bold;">Technology:</td><td>' + technology + '</td></tr>';
            emailBody += '<tr><td style="padding: 8px 0; font-weight: bold;">Status:</td><td><span style="color: #2e844a; font-weight: bold;">Submitted</span></td></tr>';
            emailBody += '<tr><td style="padding: 8px 0; font-weight: bold;">Total Questions:</td><td>' + answers.size() + '</td></tr>';
            emailBody += '</table>';
            emailBody += '</div>';
            
            // Footer
            emailBody += '<div style="margin-top: 30px; padding-top: 20px; border-top: 1px solid #ddd; text-align: center; color: #666;">';
            emailBody += '<p style="margin: 5px 0;">This is an automated notification from the Recruitment System.</p>';
            emailBody += '</div>';
            
            emailBody += '</div></body></html>';
            
            mail.setHtmlBody(emailBody);
            
            // Send email
            Messaging.sendEmail(new Messaging.SingleEmailMessage[] { mail });
            
        } 
        catch (Exception e) 
        {
            System.debug('Error sending email: ' + e.getMessage());
            // Don't throw exception to prevent blocking the main process
        }
    }
    
    @AuraEnabled(cacheable=true)
    public static List<Technology__c> getExamDuration()
    {
        try 
        {
            return [SELECT Id, Name, Duration__c FROM Technology__c];
        } 
        catch (Exception e) 
        {
            throw new AuraHandledException(e.getMessage());
        }
    }
    
    // CHANGED: expiry check, saves Exam_Start_Time__c once, returns remainingSeconds
    @AuraEnabled
    public static CandidateWrapper getCandidateDetails(String email)
    {
        try 
        {
            System.debug('Running as user: ' + UserInfo.getUserName() + ' | Id: ' + UserInfo.getUserId());
            Candidate__c candidate = [SELECT Id, Candidate_Email__c, Exam_Start_Time__c, Link_Expiry_Time__c, Job_Description__r.Exam_Duration_In_Minutes__c
                                      , Job_Description__r.Technology__r.Name, Job_Description__r.Technology__r.Duration__c, Job_Description__r.Recruiter_Name__r.Email
                                      FROM Candidate__c 
                                      WHERE Candidate_Email__c =: email LIMIT 1];
            
            if(candidate != null) 
            {
                // NEW: block expired links, unless the exam was already started (so a refresh mid-exam still works)
                if (candidate.Exam_Start_Time__c == null
                    && candidate.Link_Expiry_Time__c != null
                    && System.now() > candidate.Link_Expiry_Time__c)
                {
                    throw new AuraHandledException('Your exam link has expired. Please contact recruiter.');
                }
                
                List<Question_Answer__c> qAns = [SELECT Id, Name, Question__c, Answer__c FROM Question_Answer__c WHERE Candidate__c =: candidate.Id ORDER BY Name];
                
                CandidateWrapper wrapper = new CandidateWrapper();
                wrapper.candidateId = candidate.Id;
                wrapper.candidateEmail = candidate.Candidate_Email__c;
                wrapper.technologyName = candidate.Job_Description__r.Technology__r.Name;
                wrapper.recruiterEmail = candidate.Job_Description__r.Recruiter_Name__r.Email;
                
                wrapper.examTiming = String.valueOf(candidate.Job_Description__r.Exam_Duration_In_Minutes__c);
                if(string.isEmpty(wrapper.examTiming))
                {
                    wrapper.examTiming = String.valueOf(candidate.Job_Description__r.Technology__r.Duration__c);
                }
                
                // NEW: save start time only the FIRST time the exam is started
                if (candidate.Exam_Start_Time__c == null)
                {
                    candidate.Exam_Start_Time__c = System.now();
                    update candidate;
                }
                
                // NEW: calculate remaining seconds on the server
                Decimal totalSeconds = (String.isNotBlank(wrapper.examTiming) ? Decimal.valueOf(wrapper.examTiming) : 1) * 60;
                Long elapsedSeconds = (System.now().getTime() - candidate.Exam_Start_Time__c.getTime()) / 1000;
                Long remaining = totalSeconds.longValue() - elapsedSeconds;
                wrapper.remainingSeconds = (remaining > 0) ? remaining.intValue() : 0;
                
                wrapper.qAnDetails = new List<QuestionsAnswerWrapper>();
                
                for (Question_Answer__c qa : qAns) 
                {
                    QuestionsAnswerWrapper qWrap = new QuestionsAnswerWrapper();
                    qWrap.Id = qa.Id;
                    qWrap.question = qa.Question__c;
                    qWrap.answer = qa.Answer__c;
                    wrapper.qAnDetails.add(qWrap);
                }
                return wrapper;
            } 
            else 
            {
                throw new AuraHandledException('No candidate found with this email. Please contact recruiter.');
            }
        } 
        catch (Exception e) 
        {
            throw new AuraHandledException(e.getMessage());
        }
    }
    
    public class CandidateWrapper 
    {
        @AuraEnabled public Id candidateId { get; set; }
        @AuraEnabled public String candidateEmail { get; set; }
        @AuraEnabled public String technologyName { get; set; }
        @AuraEnabled public String examTiming { get; set; }
        @AuraEnabled public Integer remainingSeconds { get; set; }   // NEW
        @AuraEnabled public String recruiterEmail { get; set; }
        @AuraEnabled public List<QuestionsAnswerWrapper> qAnDetails { get;set; }
    }
    
    public class QuestionsAnswerWrapper 
    {
        @AuraEnabled public string id { get;set; }
        @AuraEnabled public string question { get;set; }
        @AuraEnabled public string answer { get;set; }
    }
}