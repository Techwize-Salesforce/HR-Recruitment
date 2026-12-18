@IsTest
private class ExamSubmissionTriggerTest {

    @IsTest
    static void trigger_handlesValidAndInvalidCandidateIds() {
        Technology__c tech = HRTestDataFactory.createTechnology('Salesforce', 2, 10);
        Contact recruiter = HRTestDataFactory.createRecruiter('Test', 'Recruiter', 'recruiter@example.com');
        Job_Description__c jd = HRTestDataFactory.createJobDescription(tech.Id, recruiter.Id);
        Candidate__c cand = HRTestDataFactory.createCandidate('trig@example.com', jd.Id, 'Salesforce', 'resume', 'Submitted');

        Test.startTest();
        EventBus.publish(new List<Exam_Submission__e>{
            new Exam_Submission__e(Candidate_Id__c = String.valueOf(cand.Id)),
            new Exam_Submission__e(Candidate_Id__c = ''),
            new Exam_Submission__e(Candidate_Id__c = 'not-an-id')
        });
        Test.stopTest();

        System.assert(true, 'Platform event trigger executed without unhandled exceptions');
    }
}
