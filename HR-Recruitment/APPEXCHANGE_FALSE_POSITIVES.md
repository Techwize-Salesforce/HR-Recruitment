# AppExchange Security Review — False Positive Documentation

## 1. Document Control & Scan Metadata

| Field | Value |
| :--- | :--- |
| **Package Name** | Techwize HR360 |
| **Namespace** | `Techwize_HR360` |
| **API Version** | `68.0` |
| **Scanner** | Salesforce Force.com Source Scanner (Checkmarx) |
| **Scan ID** | `a0OjW000000OgnhUAC` |
| **Previous Scan Ref** | `a0OjW000000OYF3UAO` (previous `36`-issue scan prior to `ExamPlatform.page` / `HR360SetupController` updates) |
| **Job Type** | `ZIP_UPLOAD` |
| **Preset** | `PortalAll` |
| **Service Version** | `v3.2` |
| **CxEngine Version** | `9.7` |
| **Scan Start** | `2026-12-28 16:32:02` |
| **Scan End** | `2026-12-28 20:33:21` |
| **Total Security Issues Reported** | `25` |
| **Total Quality Issues Reported** | `11` |
| **Total Findings Reported** | `36` |
| **Checkmarx Findings Documented** | `36` (`25` Security + `11` Quality) |
| **Salesforce Code Analyzer (`v0.54.0`)** | `25` (`sfge` `18` + `pmd` `7` — all on `ExamPlatformController.cls`, `Dec 24, 2026`) |
| **Remaining Valid Issues to Remediate** | `0` |

---

## 2. Executive Summary

| # | Checkmarx Query | Group / Severity | Reported | False Positive | To Fix |
| :--- | :--- | :--- | :---: | :---: | :---: |
| 1 | SOQL SOSL Injection | Apex Critical Security Risk | 1 | 1 | 0 |
| 2 | Apex CRUD Violation | Apex High Security Risk | 2 | 2 | 0 |
| 3 | Client DOM XSS | JavaScript High Risk | 2 | 2 | 0 |
| 4 | FLS Update (`Apex CRUD Update Violation`) | Apex Serious Security Risk | 8 | 8 | 0 |
| 5 | Sharing | Apex Serious Security Risk | 5 | 5 | 0 |
| 6 | Apex SOQL SOSL User Mode Missing | Apex Medium Security Risk | 4 | 4 | 0 |
| 7 | Apex CSRF In Aura LWC | Apex Medium Security Risk | 3 | 3 | 0 |
| 8 | DML Statements Inside Loops | Apex Code Quality | 11 | 11 | 0 |
| | **Total** | | **36** | **36** | **0** |

> **Remediation Note vs. Previous Scans (`a0OjW000000OXkPUAW` → `a0OjW000000OYF3UAO` → `a0OjW000000OgnhUAC`):**
> All valid Quality findings from `a0OjW000000OXkPUAW` (`Queries With No Where Or Limit Clause`: `2` → `0`; real `DML Statements Inside Loops`: `6` → `0`) and `FLS Create` (`13` → `0`) remain resolved. In `a0OjW000000OgnhUAC`, all `36` reported findings remain unchanged in count (`25` Security + `11` Quality) and are false positives as detailed below (with updated line numbers and the `Sharing` Path 1 Similarity ID resulting from `ExamPlatform.page` referencing `ExamPlatformController` for dynamic namespace resolution).

---

## 3. SOQL SOSL Injection (Apex Critical Security Risk — 1 False Positive)

**Scanner Reference:** https://developer.salesforce.com/docs/atlas.en-us.secure_coding_guide.meta/secure_coding_guide/secure_coding_sql_injection.htm

| Path | Similarity ID | File & Lines | Source → Sink |
| :---: | :---: | :--- | :--- |
| 1 | `166373927` | `classes/ProcessResumeController.cls` (L98 → L136) | `resumeText` → `emailPattern.matcher(resumeText)` → `emailMatcher.find()` |

### Technical Analysis & Justification
The scanner flags `resumeText` (an input parameter to `createCandidateWithFile`) flowing into `Pattern.matcher()` / `Matcher.find()`:
```apex
Pattern emailPattern = Pattern.compile('[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}');
Matcher emailMatcher = emailPattern.matcher(resumeText);
String extractedEmail = '';
if (emailMatcher.find()) {
    extractedEmail = emailMatcher.group(0);
}
```
This is a **static regex match** used solely to extract the candidate's email address from uploaded resume text. `resumeText` is **never** concatenated into a SOQL or SOSL query string. All SOQL queries in `ProcessResumeController` are static inline queries using bind variables (`:extractedEmail`, `:selectedTechnology`, `:jdId`) and enforce `WITH USER_MODE`.

### Mitigating Controls
- Zero dynamic SOQL/SOSL queries exist in the class.
- `resumeText` is length-capped to `Candidate__c.Resume_Text__c.getDescribe().getLength()` (L112–L115) before processing.
- All subsequent queries bind `:extractedEmail` strictly as a typed variable with `WITH USER_MODE`.

---

## 4. Apex CRUD Violation (Apex High Security Risk — 2 False Positives)

**Scanner Reference:** https://developer.salesforce.com/docs/atlas.en-us.apexcode.meta/apexcode/apex_classes_perms_enforcing.htm

| Path | Similarity ID | File & Lines | Operation Flagged |
| :---: | :---: | :--- | :--- |
| 1 | `-1587967297` | `classes/ExamPlatformController.cls` (L160–L302) | `Messaging.sendEmail(...)` in `sendEmailToRecruiter` |
| 2 | `1586417411` | `classes/ProcessResumeController.cls` (L298–L305 → L22–L83) | `Messaging.sendEmail(...)` in `sendVerificationCode` |

### Technical Analysis & Justification
- **Path 1 (`-1587967297`) — `ExamPlatformController.submitExamAnswers` → `sendEmailToRecruiter`:**
  This method runs in the public, unauthenticated Site Guest User context for candidates submitting an online screening exam. Salesforce Guest User licenses are intentionally restricted from holding Edit CRUD permissions on custom objects. Access to the candidate record is strictly gated server-side by matching `Candidate_Email__c`, `Verification_Code__c`, `Test_Status__c == 'Not Started'`, `Scheduled_Exam_Time__c`, and `Link_Expiry_Time__c`. The recruiter recipient email (`recruiterEmail`) is queried directly from `Job_Description__r.Recruiter_Name__r.Email` on the database record — never supplied by the client.
- **Path 2 (`1586417411`) — `ProcessResumeController.sendEmailToCandidate` → `sendVerificationCode`:**
  This method runs for authenticated internal HR/Admin users. Both queries (`Candidate__c` at L26 and L300) execute with `WITH USER_MODE`, and the verification code update (`update as user candidate;` at L42) enforces user-mode CRUD/FLS. The scanner flags the outbound `Messaging.sendEmail()` call at L83 as a CRUD sink even though no database mutation occurs there.

### Mitigating Controls
- `ProcessResumeController` enforces `with sharing`, `WITH USER_MODE`, and `as user` DML throughout.
- `ExamPlatformController.sendEmailToRecruiter` HTML-escapes all interpolated candidate fields (`escapeHtml4()` at L277–L279) and never accepts recipient addresses from client input.
- `Exam_Platform_Guest_Access` permission set grants only read-only object/field permissions (no `allowEdit` / `allowDelete`).

---

## 5. Client DOM XSS (JavaScript High Risk — 2 False Positives)

**Scanner Reference:** https://www.owasp.org/index.php/DOM_based_XSS_Prevention_Cheat_Sheet

| Path | Similarity ID | File & Lines | Source → Sink |
| :---: | :---: | :--- | :--- |
| 1 | `-2047836918` | `lwc/examPlatform/examPlatform.js` (L113–L116) → `examPlatform.html` (L100) | `URLSearchParams.get('email')` → `<lightning-input type="email" value={email}>` |
| 2 | `-649428787` | `lwc/examPlatform/examPlatform.js` (L113–L116 → L45–L53 → L28–L29) → `examPlatform.html` (L4) | `URLSearchParams.get('email')` → `checkCandidateEligibility` response → `<span>{toastMessage}</span>` |

### Technical Analysis & Justification
Both flows pass values exclusively through **Lightning Web Components (LWC) declarative template binding**, which automatically encodes/escapes all output as text:
- **Path 1 (`-2047836918`):** `email` is trimmed and bound to the `value` attribute of `<lightning-input type="email" value={email}>` — never injected as HTML markup.
- **Path 2 (`-649428787`):** `this.email` is sent as a parameter to `ExamPlatformController.checkCandidateEligibility`. The server returns static status messages (or a formatted `Datetime.format()` timestamp for scheduled exams) — it does **not** echo the raw `email` parameter back into `toastMessage`. Furthermore, `<span>{toastMessage}</span>` uses standard LWC text interpolation, which HTML-escapes all content.

### Mitigating Controls
- Zero use of `innerHTML`, `outerHTML`, `document.write`, `eval`, or `lwc:dom="manual"` anywhere in `examPlatform`.
- LWC Lightning Locker / Lightning Web Security (LWS) framework enforces automatic DOM sanitization and context-aware escaping on all `{expression}` bindings.

---

## 6. FLS Update / Apex CRUD Update Violation (Apex Serious Security Risk — 8 False Positives)

**Scanner Reference:** https://developer.salesforce.com/docs/atlas.en-us.apexcode.meta/apexcode/apex_classes_perms_enforcing.htm

### 6A. `ExamPlatformController.cls` (2 Findings — Guest User Portal)

| Path | Similarity ID | File & Line | Object & Field |
| :---: | :---: | :--- | :--- |
| 1 | `2136461547` | `classes/ExamPlatformController.cls` (L120–L121) | `Candidate__c.Exam_Start_Time__c` |
| 3 | `457675995` | `classes/ExamPlatformController.cls` (L215–L216) | `Candidate__c.Test_Status__c` |

**Justification:**
Both updates occur inside the public Site Guest User exam portal (`ExamPlatformController`), where candidates are not Salesforce licensed users. Salesforce Guest User licenses explicitly forbid granting Edit object/field permissions (attempting to assign Edit FLS fails with *"The user license doesn't allow the permission: Edit Candidates"*).
- `Exam_Start_Time__c` (L120) is set **only server-side** to `System.now()` the first time the exam is loaded (when previously `null`) to prevent client-side timer manipulation.
- `Test_Status__c` (L215) is set **only server-side** to the hardcoded literal `'Submitted'` after verifying the candidate and saving answers.
- Neither field accepts any value from the client.

### 6B. `HR360SetupController.cls` (6 Findings — User Mode Already Enforced)

| Path | Similarity ID | File & Line | Object & Field |
| :---: | :---: | :--- | :--- |
| 2 | `1936158292` | `classes/HR360SetupController.cls` (L157 → L170) | `AI_Config__c.Last_Saved_On__c` |
| 4 | `-1026912412` | `classes/HR360SetupController.cls` (L156 → L170) | `AI_Config__c.Last_Saved_By__c` |
| 5 | `210114609` | `classes/HR360SetupController.cls` (L155 → L170) | `AI_Config__c.Is_Configured__c` |
| 6 | `260574888` | `classes/HR360SetupController.cls` (L151 → L170) | `AI_Config__c.Provider__c` |
| 7 | `-1892018339` | `classes/HR360SetupController.cls` (L153 → L170) | `AI_Config__c.API_Key__c` |
| 8 | `-406682343` | `classes/HR360SetupController.cls` (L139 → L170) | `AI_Config__c.Model__c` |

**Justification:**
This is a **scanner parser false positive**. Line 170 of `HR360SetupController.cls` already enforces full CRUD and FLS using Apex User Mode DML:
```apex
if (isNew) { insert as user ai; } else { update as user ai; }
if (!others.isEmpty()) { update as user others; }
```
Additionally, `AI_Config__c` is a **protected custom setting** restricted to HR360 administrators. `Provider__c` is validated against `HR360Constants.VALID_PROVIDERS` allowlist; `Model__c` is assigned from `HR360Constants.DEFAULT_MODELS`; `Last_Saved_By__c` and `Last_Saved_On__c` are populated server-side from `UserInfo.getName()` and `System.now()`.

---

## 7. Sharing (Apex Serious Security Risk — 5 False Positives)

**Scanner Reference:** https://www.salesforce.com/us/developer/docs/apexcode/Content/apex_classes_keywords_sharing.htm

| Path | Similarity ID | File & Line | Class | Business & Security Justification |
| :---: | :---: | :--- | :--- | :--- |
| 1 | `851677866` | `pages/ExamPlatform.page` (L1) → `classes/ExamPlatformController.cls` (L8) | `ExamPlatformController` | Dedicated controller for the unauthenticated public exam portal (Force.com Site / LWR). `ExamPlatform.page` binds `controller="ExamPlatformController"` solely to invoke the read-only `getComponentNamespace()` helper so Lightning Out resolves the managed package namespace dynamically in subscriber orgs. Guest Users cannot own `Candidate__c` or `Question_Answer__c` records; running `with sharing` would block all exam access. Every `@AuraEnabled` method enforces strict server-side verification (`Candidate_Email__c`, `Verification_Code__c`, `Test_Status__c`, `Scheduled_Exam_Time__c`, `Link_Expiry_Time__c`) and ownership checks (IDOR prevention on `Question_Answer__c` IDs at L190–L208). |
| 2 | `-1982064963` | `classes/LLMQuestionUtil.cls` (L1) | `LLMQuestionUtil` | Shared utility class invoked by both authenticated controllers (`ProcessResumeController`) and asynchronous system evaluation (`CandidateEvaluationQueueable` / `Automated Process`). `getActiveConfig()` queries the `AI_Config__c` custom setting with `WITH USER_MODE`; all other methods are pure in-memory prompt/JSON helpers with no database queries or DML. |
| 3 | `431467683` | `classes/LLMEvaluationService.cls` (L1) | `LLMEvaluationService` | Executes AI evaluation and writes scores (`Score__c`, `Overall_Score__c`, `Test_Status__c = 'Evaluated'`) via `update as system`. Required because post-exam evaluation runs asynchronously in the `Automated Process` context (triggered by `Exam_Submission__e` Platform Event) after a Guest User submits an exam — a context where no candidate/recruiter record ownership exists. |
| 4 | `1451030397` | `classes/ErrorLogService.cls` (L7) | `ErrorLogService` | Write-only centralized error logger (`insert as system`). Must succeed regardless of the caller's sharing context (including Guest Users and Flows) so runtime exceptions are never silently dropped. Exposes no read/query methods or `@AuraEnabled` endpoints. |
| 5 | `1872059107` | `classes/CandidateEvaluationQueueable.cls` (L1) | `CandidateEvaluationQueueable` | Asynchronous `Queueable` job enqueued by `ExamSubmissionTrigger` (`Automated Process` user) upon `Exam_Submission__e` Platform Event publication. Queries only the single `Candidate__c` record and its child `Question_Answer__c` records for the submitted `candidateId` and delegates scoring to `LLMEvaluationService`. |

---

## 8. Apex SOQL SOSL User Mode Missing (Apex Medium Security Risk — 4 False Positives)

**Scanner Reference:** https://developer.salesforce.com/docs/atlas.en-us.apexcode.meta/apexcode/apex_classes_enforce_usermode.htm

| Path | Similarity ID | File & Lines | Query Location |
| :---: | :---: | :--- | :--- |
| 1 | `175412940` | `classes/ExamPlatformController.cls` (L87 → L91 → L233–L234) | `verifyCode` → `findVerifiedCandidate` |
| 2 | `-5896236` | `classes/ExamPlatformController.cls` (L100 → L105 → L233–L234) | `getExamDetails` → `findVerifiedCandidate` |
| 3 | `-267196404` | `classes/ExamPlatformController.cls` (L160 → L165 → L233–L234) | `submitExamAnswers` → `findVerifiedCandidate` |
| 4 | `-1737337818` | `classes/ExamPlatformController.cls` (L35 → L44) | `checkCandidateEligibility` |

### Technical Analysis & Justification
All 4 findings reference static inline SOQL queries inside `ExamPlatformController.cls`, the public guest-facing exam controller:
- **Path 4 (`-1737337818`, L44):** Checks candidate eligibility (`Test_Status__c`, `Verification_Code__c` non-blank check, `Scheduled_Exam_Time__c`, `Link_Expiry_Time__c`) for an email address. It **never** returns the verification code, candidate record Id, or any PII to the client — only `{ isEligible: Boolean, message: String }`.
- **Paths 1–3 (`175412940`, `-5896236`, `-267196404`, L234):** `findVerifiedCandidate()` queries `Candidate__c` by bound `:email` and validates `Verification_Code__c`, `Test_Status__c`, `Scheduled_Exam_Time__c`, and `Link_Expiry_Time__c` server-side before returning any record.

**Why `WITH USER_MODE` cannot be applied here:** Guest User licenses in Salesforce cannot hold Edit FLS on `Candidate__c` / `Question_Answer__c` and cannot query cross-object recruiter email fields under strict `USER_MODE` across all Force.com Site / LWR Guest configurations without granting overly broad permissions. All inputs use bound Apex variables (zero SOQL injection risk), and field exposure is strictly minimized through purpose-built wrapper classes (`VerificationCheckResult`, `ExamDetailsWrapper`, `QuestionWrapper`).

---

## 9. Apex CSRF In Aura LWC (Apex Medium Security Risk — 3 False Positives)

**Scanner Reference:** https://developer.salesforce.com/docs/atlas.en-us.packagingGuide.meta/packagingGuide/secure_code_violation_request_forgery.htm

| Path | Similarity ID | LWC Trigger → Apex Method | File & Lines |
| :---: | :---: | :--- | :--- |
| 1 | `771438336` | `processResume.js` (`handleUpload` button click) → `ProcessResumeController.createCandidateWithFile` | `processResume.js` L192 → `ProcessResumeController.cls` L98 |
| 2 | `-627979148` | `examPlatform.js` (`startExam` button click) → `ExamPlatformController.getExamDetails` | `examPlatform.js` L91 → `ExamPlatformController.cls` L121 |
| 3 | `2088830189` | `examPlatform.js` (`okSubmit`/`confirmSubmit` click) → `ExamPlatformController.submitExamAnswers` | `examPlatform.js` L204 → `ExamPlatformController.cls` L160 |

### Technical Analysis & Justification
None of these Apex methods execute on component initialization (`connectedCallback` / Aura `init` handler):
1. **`createCandidateWithFile` (`771438336`):** Invoked **only** when an authenticated internal user explicitly checks the LLM consent checkbox and clicks the **Upload** button (`handleUpload`).
2. **`getExamDetails` (`-627979148`):** Invoked **only** after the candidate enters their email, passes server-side `Verification_Code__c` verification, checks the exam instructions consent checkbox, and explicitly clicks **Start Exam**.
3. **`submitExamAnswers` (`2088830189`):** Invoked **only** when the candidate clicks **Submit Test** and confirms the submission modal (or when the server-computed exam timer expires during an active exam session). It re-verifies `email` and `verificationCode` server-side before saving answers.

### Mitigating Controls
- Zero DML executes during `connectedCallback()` or page load in either LWC.
- Lightning Aura/LWC server actions include Salesforce's built-in CSRF token protection for authenticated contexts.
- Public exam actions require a 6-digit `Crypto.getRandomInteger()`-generated `Verification_Code__c` validated server-side on every call.

---

## 10. DML Statements Inside Loops (Apex Code Quality — 11 False Positives)

**Scanner Reference:** https://developer.salesforce.com/wiki/apex_code_best_practices

### 10A. Bulkified Collection-to-Helper Pattern Flagged by Dataflow Analysis (8 False Positives)

| Path | Similarity ID | Source Loop File & Lines | Single Bulk DML Location (Outside All Loops) |
| :---: | :---: | :--- | :--- |
| 1 | `2103874998` | `triggers/ExamSubmissionTrigger.trigger` (L3 → L15) | `ExamSubmissionTrigger.trigger` L21 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 2 | `-1006591459` | `classes/RegenerateCandidateQuestionsAction.cls` (L100 → L169) | `RegenerateCandidateQuestionsAction.cls` L201 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 3 | `-488482011` | `classes/ScheduleCandidateExamAction.cls` (L167 → L189) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 4 | `-1243179969` | `classes/ScheduleCandidateExamAction.cls` (L198 → L213) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 5 | `1724890949` | `classes/ScheduleCandidateExamAction.cls` (L219 → L230) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 9 | `2099844367` | `classes/ScheduleCandidateExamAction.cls` (L93 → L145 → L189) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 10 | `-524568641` | `classes/ScheduleCandidateExamAction.cls` (L158 → L166 → L189) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |
| 11 | `-2146021217` | `classes/ScheduleCandidateExamAction.cls` (L67 → L75 → L189) | `ScheduleCandidateExamAction.cls` L237 → `ErrorLogService.cls` L77 (`insert as system logs;`) |

**Technical Analysis & Justification:**
All 8 findings trace standard Salesforce **bulkification**: an in-memory `List<Error_Log__c> errorLogs` (or staging map/list) is populated inside one or more `for` loops, and **after all loops exit**, a single batch helper call (`ErrorLogService.logBatch(errorLogs);`) executes a single `insert as system logs;` statement.
- **ExamSubmissionTrigger.trigger:** Loop finishes at L18; `if (!errorLogs.isEmpty()) { ErrorLogService.logBatch(errorLogs); }` runs **once** at L20–L22.
- **RegenerateCandidateQuestionsAction.cls:** Loop finishes at L173; bulk `delete as user`, `insert as user`, and `ErrorLogService.logBatch(errorLogs)` execute **once** outside the loop at L175–L202.
- **ScheduleCandidateExamAction.cls:** All 6 paths (`3, 4, 5, 9, 10, 11`) trace different sequential `for` loops in `scheduleExam()` (`requests` ID collection at L67, validation/staging at L93, `updates` list build at L158, `Database.SaveResult` check at L167, `Messaging.SendEmailResult` check at L198, and exception catch at L219) that converge on the **single** `ErrorLogService.logBatch(errorLogs);` call **outside all loops** at L237.

### 10B. Pre-Existing Test-Loop & Pure In-Memory Loop False Positives (3 False Positives)

| Path | Similarity ID | File & Line | Actual Loop Behavior |
| :---: | :---: | :--- | :--- |
| 6 | `268661464` | `classes/HR360SetupControllerTest.cls` (L140 → L142) → `HR360SetupController.saveAi` (L170) | **Test class only.** Loop iterates over 9 deliberately invalid JSON payloads asserting each throws `AuraHandledException` during validation before any DML is reached. |
| 7 | `652267672` | `classes/HR360SetupControllerTest.cls` (L140 → L142) → `HR360SetupController.saveSite` (L206) | **Test class only.** Same negative-validation loop; invalid requests fail validation before reaching `upsert as user siteCfg;`. |
| 8 | `938130498` | `classes/LLMQuestionUtil.cls` (L128) → `ProcessResumeController.saveGeneratedQuestions` (L292) | **No DML in loop.** The loop in `LLMQuestionUtil.parseQuestions()` only populates an in-memory `List<String> results`. `ProcessResumeController.saveGeneratedQuestions()` executes a single bulk `insert as user records;` outside its loop (L292). |

---

## 11. Salesforce Code Analyzer (`v0.54.0` — `25` False Positives on `ExamPlatformController.cls`)

**Scan Date:** `2026-12-24 12:27 PM` | **Engines:** `sfge` `v0.26.0`, `pmd` `v0.48.0` | **Severity:** All `25` are `Severity 2: High`

> **Note:** The line numbers below reflect the `2026-12-24` Code Analyzer run; in the `2026-12-28` build (`a0OjW000000OgnhUAC`), lines in `ExamPlatformController.cls` shifted by `+9` due to adding `getComponentNamespace()`.

All `25` violations reported by Salesforce Code Analyzer occur exclusively in `force-app/main/default/classes/ExamPlatformController.cls`, which is the dedicated Force.com Site / Experience Cloud (LWR) **Site Guest User** controller for candidates taking an exam.

### 11A. Findings Summary

| Rule | Engine | Count | Exact Line(s) Flagged in `ExamPlatformController.cls` |
| :--- | :---: | :---: | :--- |
| `ApexFlsViolation` | `sfge` | 9 | `L26→L35` (`READ Candidate__c`), `L78→L225` (`READ Candidate__c`), `L91→L225` (`READ Candidate__c`), `L91→L120` (`READ Question_Answer__c`), `L91→L112` (`UPDATE Candidate__c`), `L151→L225` (`READ Candidate__c`), `L151→L173` (`READ Question_Answer__c`), `L151→L203` (`UPDATE Question_Answer__c`), `L151→L207` (`UPDATE Candidate__c`) |
| `DatabaseOperationsMustUseWithSharing` | `sfge` | 9 | `L26→L35`, `L78→L225`, `L91→L112`, `L91→L120`, `L91→L225`, `L151→L173`, `L151→L203`, `L151→L207`, `L151→L225` |
| `ApexCRUDViolation` | `pmd` | 7 | `L35:41–40:10`, `L112:13–112:30`, `L120:41–126:10`, `L173:86–178:10`, `L203:13–203:29`, `L207:9–207:26`, `L225:41–235:10` |
| **Total** | | **25** | *(All `25` in `ExamPlatformController.cls`)* |

### 11B. Technical Analysis & Why These Are False Positives

1. **`DatabaseOperationsMustUseWithSharing` (`9` findings):**
   Unauthenticated Site Guest Users do not own `Candidate__c` or `Question_Answer__c` records. Declaring `ExamPlatformController` as `with sharing` blocks Guest Users from loading or submitting their assigned exam without opening org-wide sharing rules publicly. Running `without sharing` with explicit server-side credential gating is required by Salesforce's Guest User architecture.
2. **`ApexFlsViolation` & `ApexCRUDViolation` on `UPDATE` (`L112`, `L203`, `L207` — `6` findings):**
   Salesforce Site Guest User licenses **strictly prohibit** granting Edit object or field permissions (`allowEdit` / `editable` fail assignment with *"The user license doesn't allow the permission: Edit Candidates"*). Adding `as user` or `isUpdateable()` checks would break exam start (`Exam_Start_Time__c`) and submission (`Answer__c`, `Is_Answered__c`, `Test_Status__c`) for every candidate.
   - `Exam_Start_Time__c` (L111) is set **only server-side** to `System.now()` when `null`.
   - `Test_Status__c` (L206) is set **only server-side** to the hardcoded literal `'Submitted'`.
   - `Question_Answer__c` updates (L193–L203) validate ownership against `Candidate__c = :candidate.Id` (IDOR prevention) so a guest user can only update answers belonging to their verified `Candidate__c`.
3. **`ApexFlsViolation` & `ApexCRUDViolation` on `READ` (`L35`, `L120`, `L173`, `L225` — `10` findings):**
   - `L35` and `L225` query `Candidate__c` fields used purely for server-side verification (`Verification_Code__c`, `Link_Expiry_Time__c`, `Candidate_Email__c`) and recruiter notification (`Job_Description__r.Recruiter_Name__r.Email`). Granting Guest User FLS to `Verification_Code__c` or `Contact.Email`—or enforcing `WITH USER_MODE` on `L35`/`L225`—would either leak sensitive fields or throw FLS `QueryException` for Guest Users (`Exam_Platform_Guest_Access` intentionally grants least-privilege Read only).
   - `L120` and `L173` query `Question_Answer__c` strictly scoped to `WHERE Candidate__c = :candidate.Id` **only after** `findVerifiedCandidate()` has verified `Candidate_Email__c` + `Verification_Code__c` + `Test_Status__c == 'Not Started'` + schedule/expiry window.

### 11C. Mitigating Controls
- Every `@AuraEnabled` entry point (`checkCandidateEligibility`, `verifyCode`, `getExamDetails`, `submitExamAnswers`) enforces server-side verification before reading or updating any records; `Verification_Code__c`, `Candidate__c.Id`, and internal recruiter PII are never returned to the client.
- All SOQL queries use bind variables (`:normalizedEmail`, `:email`, `:candidate.Id`), eliminating SOQL injection.
- `submitExamAnswers` builds `ownedQuestions` (`Map<Id, Question_Answer__c>`) and ignores any submitted `Question_Answer__c` Id not owned by the verified candidate (prevents IDOR).
- All candidate fields interpolated into `sendEmailToRecruiter` are HTML-escaped via `.escapeHtml4()`.

---

## 12. Submission Sign-Off

| Role | Name | Date | Signature / Status |
| :--- | :--- | :--- | :--- |
| Prepared By | Engineering Team — Techwize HR360 | `2026-12-29` | Ready for Review |
| Security Reviewer (Vendor) | _[Insert Name]_ | _[YYYY-MM-DD]_ | Pending |
| AppExchange Case / Scan Ref | Checkmarx `a0OjW000000OgnhUAC` / Code Analyzer `v0.54.0` | `2026-12-28` / `2026-12-24` | Submitted |
