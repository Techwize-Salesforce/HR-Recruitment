import { LightningElement, track, wire } from 'lwc';
import LightningAlert from 'lightning/alert';
import getExamDuration from '@salesforce/apex/ResumeQnAService.getExamDuration';
import getCandidateDetails from '@salesforce/apex/ResumeQnAService.getCandidateDetails';
import getVerificationCode from '@salesforce/apex/ResumeQnAService.getVerificationCode';
import saveQnA from '@salesforce/apex/ResumeQnAService.saveQnA';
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
    propertiesToOmmitFromQuestions = ['number'];
    @track allExamTimings;
    candidateTechnology;
    candidateId;
    verificationCode = '';
    generatedVerificationCode;
    backgroundImage = `background-image: url(${examBackground});`;
    showToast = false;
    isAccepted = false;
    toastMessage = '';
    toastType = '';
    showConfirmModal = false;
    recruiterEmail;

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
        getVerificationCode({ email: this.email })
            .then(result => {
                console.log('OUTPUT : ', result);
                // Error messages from Apex start with "Please" or "You" (includes "Your exam link has expired...")
                if(result.startsWith('Please') || result.startsWith('You')) {
                    this.showCustomToast(result, 'error');
                } else {
                    console.log('generatedVerificationCode : ', result);
                    this.generatedVerificationCode = result.trim();
                    this.isEmailVerificationPending = true;
                }
            })
            .catch(error => {
                console.log('Error while fetching code : ' + JSON.stringify(error));
                const message = 'Something unexpected has happened. Please contact recruiter for further actions.';
                this.showCustomToast(message, 'error');
            });
    }

    handleCodeChange(event) {
        this.verificationCode = event.target.value.trim();
    }

    handleVerifyCode() {
        if (this.verificationCode == this.generatedVerificationCode) {
            this.isEmailVerificationPending = false;
            this.isInstructionVisible = true;
        } else {
            this.showCustomToast('Invalid code. Please try again.', 'error');
        }
    }

    handleAcceptChange(event) {
        this.isAccepted = event.target.checked;
        this.isStartExamDisabled = !this.isAccepted;
    }

    startExam() {
        getCandidateDetails({ email: this.email })
            .then(result => {
                console.log('exam : ' + JSON.stringify(result));
                this.candidateTechnology = result.technologyName;
                this.candidateId = result.candidateId;
                this.recruiterEmail = result.recruiterEmail;
                // CHANGED: remaining time is calculated by the server, so a refresh does not reset the timer
                this.timeLeft = result.remainingSeconds;
                if(result.hasOwnProperty('qAnDetails') && result.qAnDetails.length > 0) {
                    this.initializeQuestions(result.qAnDetails);
                    this.isInstructionVisible = false;
                    this.isExamVisible = true;
                    this.startTimer();
                    this.preventProhibitedKeys();
                } else {
                    console.log('Questions not generated yet.');
                }
            })
            .catch(error => {
                console.log('Error while load exam : ' + JSON.stringify(error));
                this.showCustomToast('Something wrong while load exam.', 'error');
            });
    }

    connectedCallback() {}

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
        this.propertiesToOmmitFromQuestions.forEach(e => delete this.questions[e]);
        saveQnA({ candidateId: this.candidateId, technology: this.candidateTechnology, answersList: JSON.stringify(this.questions), recruiterEmail: this.recruiterEmail })
            .then(result => {
                this.showCustomToast('Test submitted successfully.', 'success');
                this.isExamVisible = false;
            })
            .catch(error => {
                console.log('Error while submitting answers : ' + JSON.stringify(error));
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

    @wire(getExamDuration, {})
    allExamDuration({error, data}) {
        if (error) {
            console.log('Error while fetching exam duration : ' + error);
        } else if (data) {
            this.allExamTimings = data;
        }
    }
}