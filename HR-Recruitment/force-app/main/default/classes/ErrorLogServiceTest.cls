@IsTest
private class ErrorLogServiceTest {

    @IsTest
    static void log_insertsErrorLogRecordForExceptionAndMessage() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            try {
                Integer x = 1 / 0;
            } catch (Exception e) {
                ErrorLogService.log('ErrorLogServiceTest', 'logMethod', e);
                ErrorLogService.log('ErrorLogServiceTest', 'logWithId', e, UserInfo.getUserId());
            }

            ErrorLogService.log('ErrorLogServiceTest', 'nullEx', null);
            ErrorLogService.logMessage(
                'Schedule_Candidate_Exam',
                'Check_Site_Config',
                'FlowFault',
                'x'.repeat(33000),
                UserInfo.getUserId(),
                'Flow'
            );

            List<Error_Log__c> logs = [
                SELECT Class_or_Flow_Name__c, Method_Name__c, Error_Type__c, Error_Message__c, Source__c, Record_Id__c
                FROM Error_Log__c
                ORDER BY CreatedDate ASC
            ];
            System.assertEquals(3, logs.size());
            System.assertEquals('Apex', logs[0].Source__c);
            System.assertEquals(String.valueOf(UserInfo.getUserId()), logs[1].Record_Id__c);
            System.assertEquals('Flow', logs[2].Source__c);
            System.assertEquals(32768, logs[2].Error_Message__c.length());
        }
    }
}
