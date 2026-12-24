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

    @IsTest
    static void logBatch_buildsAndInsertsBatchSafely() {
        HRTestDataFactory.ensureAdminPermissions();
        System.runAs(new User(Id = UserInfo.getUserId())) {
            System.assertEquals(null, ErrorLogService.buildLog('Cls', 'Mtd', null, null, 'Apex'));
            ErrorLogService.logBatch(null);
            ErrorLogService.logBatch(new List<Error_Log__c>());

            List<Error_Log__c> batch = new List<Error_Log__c>();
            try {
                Integer x = 1 / 0;
            } catch (Exception e) {
                batch.add(ErrorLogService.buildLog('BulkCls', 'bulkMtd', e, 'rec1', 'Trigger'));
            }
            batch.add(ErrorLogService.buildMessageLog('BulkCls', 'bulkMtd2', 'CustomErr', 'Batch message', 'rec2', null));

            Test.startTest();
            ErrorLogService.logBatch(batch);
            Test.stopTest();

            List<Error_Log__c> inserted = [
                SELECT Class_or_Flow_Name__c, Source__c, Error_Message__c
                FROM Error_Log__c
                WHERE Class_or_Flow_Name__c = 'BulkCls'
                ORDER BY Method_Name__c ASC
            ];
            System.assertEquals(2, inserted.size());
            System.assertEquals('Trigger', inserted[0].Source__c);
            System.assertEquals('Apex', inserted[1].Source__c);
            System.assertEquals('Batch message', inserted[1].Error_Message__c);
        }
    }
}