import { LightningElement, track } from 'lwc';
import checkCandidateEligibility from '@salesforce/apex/ExamPlatformController.checkCandidateEligibility';
import verifyCode from '@salesforce/apex/ExamPlatformController.verifyCode';
import getExamDetails from '@salesforce/apex/ExamPlatformController.getExamDetails';
import submitExamAnswers from '@salesforce/apex/ExamPlatformController.submitExamAnswers';
import examBackground from '@salesforce/resourceUrl/examBackground';

export default class ExamTracker extends LightningElement {
    timeLeft;
    timerInterval;
    formattedTime;
    @track questions = [];
    showModal = false;
    isExamVisible = false;
    isEmailVerificationPending = false;
    isInstructionVisible = false;
    email = '';
    isStartDisabled = true;
    isStartExamDisabled = true;
    verificationCode = '';
    backgroundImage = `background-image: url(${examBackground});`;
    showToast = false;
    isAccepted = false;
    toastMessage = '';
    toastType = '';
    showConfirmModal = false;

    showCustomToast(message, type) {
        this.toastMessage = message;
        this.toastType = 'custom-toast ' + type;
        this.showToast = true;

        clearTimeout(this._toastTimeout);
        this._toastTimeout = setTimeout(() => {
            this.showToast = false;
        }, 3000);
    }

    handleEmailChange(event) {
        this.email = event.target.value.trim();
        this.isStartDisabled = !this.email || !this.email.includes('@');
    }

    getCode() {
        checkCandidateEligibility({ email: this.email })
            .then(result => {
                if (result && result.isEligible) {
                    this.isEmailVerificationPending = true;
                } else {
                    const message = (result && result.message)
                        ? result.message
                        : 'Something unexpected has happened. Please contact recruiter for further actions.';
                    this.showCustomToast(message, 'error');
                }
            })
            .catch(() => {
                const message = 'Something unexpected has happened. Please contact recruiter for further actions.';
                this.showCustomToast(message, 'error');
            });
    }

    handleCodeChange(event) {
        this.verificationCode = event.target.value.trim();
    }

    handleVerifyCode() {
        if (!this.verificationCode) {
            this.showCustomToast('Please enter your verification code.', 'error');
            return;
        }
        verifyCode({ email: this.email, verificationCode: this.verificationCode })
            .then(isValid => {
                if (isValid) {
                    this.isEmailVerificationPending = false;
                    this.isInstructionVisible = true;
                } else {
                    this.showCustomToast('Invalid code. Please try again.', 'error');
                }
            })
            .catch(() => {
                this.showCustomToast('Invalid code. Please try again.', 'error');
            });
    }

    handleAcceptChange(event) {
        this.isAccepted = event.target.checked;
        this.isStartExamDisabled = !this.isAccepted;
    }

    startExam() {
        getExamDetails({ email: this.email, verificationCode: this.verificationCode })
            .then(result => {
                this.timeLeft = result.remainingSeconds != null ? result.remainingSeconds : 0;
                if (result.qAnDetails && result.qAnDetails.length > 0) {
                    this.initializeQuestions(result.qAnDetails);
                    this.isInstructionVisible = false;
                    this.isExamVisible = true;
                    this.startTimer();
                    this.preventProhibitedKeys();
                } else {
                    this.showCustomToast('Questions not generated yet. Please contact recruiter.', 'error');
                }
            })
            .catch(error => {
                const message = error && error.body && error.body.message
                    ? error.body.message
                    : 'Something wrong while loading exam.';
                this.showCustomToast(message, 'error');
            });
    }

    connectedCallback() {
        const params = new URLSearchParams(window.location.search);
        const emailParam = params.get('email');
        if (emailParam) {
            this.email = emailParam.trim();
            this.isStartDisabled = !this.email || !this.email.includes('@');
        }
    }

    initializeQuestions(listOfQuestions) {
        // Dummy Q&A
        // this.questions = Array.from({ length: 10 }, (_, i) => ({
        //     id: i + 1,
        //     text: `Question ${i + 1}: Describe your answer below.`,
        //     answer: ''
        // }));
        let questions = [];
        let i = 1;
        listOfQuestions.forEach(element => {
            questions.push({
                number: i,
                id: element.id,
                question: `${element.question}`,
                answer: ''
            });
            i++;
        });
        this.questions = questions;
    }

    startTimer() {
        this.updateFormattedTime();
        this.timerInterval = setInterval(() => {
            if (this.timeLeft > 0) {
                this.timeLeft--;
                this.updateFormattedTime();
            } else {
                clearInterval(this.timerInterval);
                this.showConfirmModal = false;
                this.showModal = true;
                setTimeout(() => {
                    this.confirmSubmit();
                }, 3000);
            }
        }, 1000);
    }

    updateFormattedTime() {
        const hours = Math.floor(this.timeLeft / 3600);
        const minutes = Math.floor((this.timeLeft % 3600) / 60);
        const seconds = this.timeLeft % 60;

        if (hours > 0) {
            this.formattedTime = 
                `${hours}:${minutes < 10 ? '0' : ''}${minutes}:${seconds < 10 ? '0' : ''}${seconds}`;
        } else {
            this.formattedTime = 
                `${minutes}:${seconds < 10 ? '0' : ''}${seconds}`;
        }
    }

    handleAnswerChange(event) {
        const id = event.target.dataset.id;
        const value = event.target.value;
        this.questions = this.questions.map(q =>
            q.id == id ? { ...q, answer: value } : q
        );
    }

    handleSubmit() {
        this.showConfirmModal = true;
    }

    cancelSubmit() {
        this.showConfirmModal = false;
    }

    okSubmit() {
        clearInterval(this.timerInterval);
        this.submitTest();
    }

    confirmSubmit() {
        this.showModal = false;
        this.submitTest();
    }

    submitTest() {
        const answersPayload = this.questions.map(q => ({
            id: q.id,
            answer: q.answer
        }));
        submitExamAnswers({
            email: this.email,
            verificationCode: this.verificationCode,
            answersJson: JSON.stringify(answersPayload)
        })
            .then(() => {
                this.showCustomToast('Test submitted successfully.', 'success');
                this.isExamVisible = false;
            })
            .catch(() => {
                const message = 'Error while submitting answers.';
                this.showCustomToast(message, 'error');
            })
            .finally(() => {
                this.isAccepted = false;
                this.questions = [];
                this.email = '';
                this.verificationCode = '';
            });
    }

    preventProhibitedKeys() {
        document.addEventListener('contextmenu', e => e.preventDefault());
        document.addEventListener('keydown', e => {
            if (
                (e.ctrlKey && ['c', 'v', 'x', 'u'].includes(e.key.toLowerCase())) ||
                e.key === 'F12'
            ) {
                e.preventDefault();
            }
        });
    }

    disconnectedCallback() {
        clearInterval(this.timerInterval);
        document.removeEventListener('contextmenu', e => e.preventDefault());
    }
}