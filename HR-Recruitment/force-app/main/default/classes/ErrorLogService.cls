/**
 * ErrorLogService
 * Centralized error logging utility for Apex classes, Triggers, and Flows.
 * Runs without sharing and swallows internal logging failures so logging
 * never masks the original error.
 */
public without sharing class ErrorLogService {

    private static final Integer MAX_SHORT = 255;
    private static final Integer MAX_LONG = 32768;

    public static void log(String className, String methodName, Exception ex) {
        log(className, methodName, ex, null, 'Apex');
    }

    public static void log(String className, String methodName, Exception ex, Id recordId) {
        log(className, methodName, ex, recordId != null ? String.valueOf(recordId) : null, 'Apex');
    }

    public static void log(String className, String methodName, Exception ex, String recordId, String source) {
        Error_Log__c entry = buildLog(className, methodName, ex, recordId, source);
        if (entry != null) {
            logBatch(new List<Error_Log__c>{ entry });
        }
    }

    public static void logMessage(String className, String methodName, String errorType, String message, String recordId, String source) {
        Error_Log__c entry = buildMessageLog(className, methodName, errorType, message, recordId, source);
        if (entry != null) {
            logBatch(new List<Error_Log__c>{ entry });
        }
    }

    /**
     * Constructs an Error_Log__c record from an Exception without performing DML.
     * Use with logBatch() inside bulkified loops.
     */
    public static Error_Log__c buildLog(String className, String methodName, Exception ex, String recordId, String source) {
        if (ex == null) {
            return null;
        }
        return new Error_Log__c(
            Class_or_Flow_Name__c = truncate(className, MAX_SHORT),
            Method_Name__c = truncate(methodName, MAX_SHORT),
            Error_Type__c = truncate(ex.getTypeName(), MAX_SHORT),
            Error_Message__c = truncate(ex.getMessage(), MAX_LONG),
            Stack_Trace__c = truncate(ex.getStackTraceString(), MAX_LONG),
            Record_Id__c = truncate(recordId, MAX_SHORT),
            Source__c = String.isNotBlank(source) ? source : 'Apex'
        );
    }

    /**
     * Constructs an Error_Log__c record from an error message without performing DML.
     * Use with logBatch() inside bulkified loops.
     */
    public static Error_Log__c buildMessageLog(String className, String methodName, String errorType, String message, String recordId, String source) {
        return new Error_Log__c(
            Class_or_Flow_Name__c = truncate(className, MAX_SHORT),
            Method_Name__c = truncate(methodName, MAX_SHORT),
            Error_Type__c = truncate(errorType, MAX_SHORT),
            Error_Message__c = truncate(message, MAX_LONG),
            Record_Id__c = truncate(recordId, MAX_SHORT),
            Source__c = String.isNotBlank(source) ? source : 'Apex'
        );
    }

    /**
     * Inserts a batch of Error_Log__c records in system mode, swallowing any
     * logging failures so diagnostic logging never masks the caller's exception.
     */
    public static void logBatch(List<Error_Log__c> logs) {
        if (logs == null || logs.isEmpty()) {
            return;
        }
        try {
            insert as system logs;
        } catch (Exception logEx) {
            System.debug('ErrorLogService failed to insert Error_Log__c: ' + logEx.getMessage());
        }
    }

    private static String truncate(String val, Integer maxLen) {
        if (val == null) {
            return null;
        }
        return val.length() > maxLen ? val.substring(0, maxLen) : val;
    }
}