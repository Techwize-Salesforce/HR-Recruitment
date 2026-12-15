import { LightningElement } from 'lwc';
import verifyCode from '@salesforce/apex/ExamLaunchService.verifyCode';
import getExamDetails from '@salesforce/apex/ExamLaunchService.getExamDetails';
import submitExam from '@salesforce/apex/ExamLaunchService.submitExam';
import examBackground from '@salesforce/resourceUrl/examBackground';
import LABELS from './labels';

const STEP = {
    EMAIL: 'email',
    CODE: 'code',
    INSTRUCTIONS: 'instructions',
    EXAM: 'exam',
    DONE: 'done'
};

const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
// Keep >= 5s so the message is readable (WCAG 2.2.1) and matches the 5s CSS animation
const TOAST_DURATION_MS = 5000;

export default class ExamPlatform extends LightningElement {
    label = LABELS;

    step = STEP.EMAIL;

    email = '';
    verificationCode = '';
    isAccepted = false;
    isLoading = false;

    questions = [];
    formattedTime = '';
    endTime;
    timerInterval;

    showConfirmModal = false;
    showTimeUpModal = false;
    isSubmitting = false;

    showToast = false;
    toastMessage = '';
    toastType = '';
    _toastTimeout;
    _modalFocused = false;

    // Static resource URL (namespace-aware, resolved by the platform in managed packages)
    backgroundUrl = examBackground;

    // ---------- step getters ----------
    get isEmailStep() { return this.step === STEP.EMAIL; }
    get isCodeStep() { return this.step === STEP.CODE; }
    get isInstructionStep() { return this.step === STEP.INSTRUCTIONS; }
    get isExamStep() { return this.step === STEP.EXAM; }

    get isNextDisabled() { return !EMAIL_REGEX.test(this.email) || this.isLoading; }
    get isVerifyDisabled() { return !this.verificationCode || this.isLoading; }
    get isStartExamDisabled() { return !this.isAccepted || this.isLoading; }

    // ---------- toast ----------
    showCustomToast(message, type) {
        this.toastMessage = message;
        this.toastType = 'custom-toast ' + type;
        this.showToast = true;

        clearTimeout(this._toastTimeout);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this._toastTimeout = setTimeout(() => {
            this.showToast = false;
        }, TOAST_DURATION_MS);
    }

    errorMessage(error, fallback) {
        return (error && error.body && error.body.message) || fallback;
    }

    // ---------- accessibility: move focus into a modal when it opens ----------
    renderedCallback() {
        const modalOpen = this.showConfirmModal || this.showTimeUpModal;
        if (modalOpen && !this._modalFocused) {
            const dialog = this.template.querySelector('section[role="alertdialog"]');
            if (dialog) {
                dialog.focus();
                this._modalFocused = true;
            }
        } else if (!modalOpen) {
            this._modalFocused = false;
        }
    }

    // ---------- step 1: email ----------
    handleEmailChange(event) {
        this.email = event.target.value.trim();
    }

    goToCodeStep() {
        this.step = STEP.CODE;
    }

    // ---------- step 2: verification code ----------
    handleCodeChange(event) {
        this.verificationCode = event.target.value.trim();
    }

    handleVerifyCode() {
        this.isLoading = true;
        verifyCode({ email: this.email, verificationCode: this.verificationCode })
            .then(() => {
                this.step = STEP.INSTRUCTIONS;
            })
            .catch(error => {
                this.showCustomToast(this.errorMessage(error, this.label.unexpectedError), 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    // ---------- step 3: instructions ----------
    handleAcceptChange(event) {
        this.isAccepted = event.target.checked;
    }

    startExam() {
        this.isLoading = true;
        getExamDetails({ email: this.email, verificationCode: this.verificationCode })
            .then(result => {
                this.questions = result.questions.map((q, index) => ({
                    number: index + 1,
                    id: q.id,
                    question: q.question,
                    answer: ''
                }));
                this.endTime = Date.now() + result.durationMinutes * 60 * 1000;
                this.step = STEP.EXAM;
                this.startTimer();
                this.addExamGuards();
            })
            .catch(error => {
                this.showCustomToast(this.errorMessage(error, this.label.loadFailed), 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    // ---------- step 4: exam ----------
    handleAnswerChange(event) {
        const id = event.target.dataset.id;
        const value = event.target.value;
        this.questions = this.questions.map(q => (q.id === id ? { ...q, answer: value } : q));
    }

    startTimer() {
        clearInterval(this.timerInterval);
        this.tick();
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.timerInterval = setInterval(() => this.tick(), 1000);
    }

    tick() {
        const remaining = Math.max(0, Math.round((this.endTime - Date.now()) / 1000));
        this.formattedTime = this.formatTime(remaining);

        if (remaining === 0) {
            clearInterval(this.timerInterval);
            this.showConfirmModal = false;
            this.showTimeUpModal = true;
            this.submitTest();
        }
    }

    formatTime(totalSeconds) {
        const hours = Math.floor(totalSeconds / 3600);
        const minutes = Math.floor((totalSeconds % 3600) / 60);
        const seconds = totalSeconds % 60;
        const mm = hours > 0 ? String(minutes).padStart(2, '0') : String(minutes);
        const ss = String(seconds).padStart(2, '0');
        return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
    }

    // ---------- submit ----------
    handleSubmit() {
        this.showConfirmModal = true;
    }

    cancelSubmit() {
        this.showConfirmModal = false;
    }

    okSubmit() {
        this.submitTest();
    }

    submitTest() {
        if (this.isSubmitting) {
            return;
        }
        this.isSubmitting = true;
        clearInterval(this.timerInterval);

        const answers = this.questions.map(q => ({ id: q.id, answer: q.answer }));

        submitExam({
            email: this.email,
            verificationCode: this.verificationCode,
            answersJson: JSON.stringify(answers)
        })
            .then(() => {
                this.removeExamGuards();
                this.questions = [];
                this.email = '';
                this.verificationCode = '';
                this.isAccepted = false;
                this.step = STEP.DONE;
                this.showCustomToast(this.label.submitted, 'success');
            })
            .catch(error => {
                this.showCustomToast(this.errorMessage(error, this.label.submitFailed), 'error');
                // Let the candidate retry; keep the clock running if time is left
                if (Date.now() < this.endTime) {
                    this.startTimer();
                }
            })
            .finally(() => {
                this.isSubmitting = false;
                this.showConfirmModal = false;
                this.showTimeUpModal = false;
            });
    }

    // ---------- copy/paste/context-menu guards ----------
    // Scoped to this component's template (not document) so nothing global is touched on the
    // shared Experience Cloud page. Best-effort deterrent only; it cannot be enforced client-side.
    blockEvent = event => {
        event.preventDefault();
    };

    blockKeys = event => {
        const key = (event.key || '').toLowerCase();
        if (((event.ctrlKey || event.metaKey) && ['c', 'v', 'x', 'u'].includes(key)) || event.key === 'F12') {
            event.preventDefault();
        }
    };

    // Warn on refresh / close: the clock restarts on reload, so protect the candidate from accidents
    warnBeforeUnload = event => {
        event.preventDefault();
        event.returnValue = '';
    };

    addExamGuards() {
        this.template.addEventListener('contextmenu', this.blockEvent);
        this.template.addEventListener('copy', this.blockEvent);
        this.template.addEventListener('cut', this.blockEvent);
        this.template.addEventListener('paste', this.blockEvent);
        this.template.addEventListener('keydown', this.blockKeys);
        window.addEventListener('beforeunload', this.warnBeforeUnload);
    }

    removeExamGuards() {
        this.template.removeEventListener('contextmenu', this.blockEvent);
        this.template.removeEventListener('copy', this.blockEvent);
        this.template.removeEventListener('cut', this.blockEvent);
        this.template.removeEventListener('paste', this.blockEvent);
        this.template.removeEventListener('keydown', this.blockKeys);
        window.removeEventListener('beforeunload', this.warnBeforeUnload);
    }

    disconnectedCallback() {
        clearInterval(this.timerInterval);
        clearTimeout(this._toastTimeout);
        this.removeExamGuards();
    }
}