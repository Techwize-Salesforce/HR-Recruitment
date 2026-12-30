import { LightningElement, track, wire } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import { loadScript } from 'lightning/platformResourceLoader';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import createCandidateWithFile from '@salesforce/apex/ProcessResumeController.createCandidateWithFile';
import getTechnologyNames from '@salesforce/apex/ProcessResumeController.getTechnologyNames';
import getJobDescriptions from '@salesforce/apex/ProcessResumeController.getJobDescriptions';
import PDFJS_WORKER from '@salesforce/resourceUrl/pdfjsWorker';
import PDFJS_LIB from '@salesforce/resourceUrl/pdfjs';
import MAMMOTH_LIB from '@salesforce/resourceUrl/mammoth';

const MAX_FILE_BYTES = 2 * 1024 * 1024; // must match MAX_FILE_BYTES in ProcessResumeController

export default class ProcessResume extends NavigationMixin(LightningElement) {
    @track isLoading = false;
    @track technologyOptions = [];
    @track filteredJdOptions = [];
    @track jdOptions = [];
    @track selectedTechnology;
    selectedJd = '';
    enableEmail = true;
    candidateId = '';

    libsLoaded = false;
    libsError = '';
    selectedFile = null;
    selectedFileName = '';
    isConsentAccepted = false;

    @wire(getJobDescriptions)
    wiredJDs({ error, data }) {
        if (data) {
            console.log('data***', data);
            this.jdOptions = data.map(jd => ({
                label: jd.Name,
                value: jd.Id,
                accId: jd.Techwize_HR360__Technology__c
            }));
            this.filteredJdOptions = [{ label: 'Select Job Description', value: 'None' }, ...this.jdOptions];
        } else if (error) {
            console.error('Error fetching JDs:', error);
        }
    }

    @wire(getTechnologyNames)
    wiredTechnologies({ error, data }) {
        if (data) {
            console.log('::: data :::', data);
            this.technologyOptions = [{ label: 'Select Technology Name', value: 'None' }];
            data.forEach(tech => {
                this.technologyOptions.push({
                    label: tech.Name,
                    value: tech.Id
                });
            });
        } else if (error) {
            console.error('Error fetching technologies:', error);
        }
    }

    // ---- Parser libraries (same loading approach as the standalone extractor) ----

    connectedCallback() {
        this.loadParserLibraries();
    }

    async loadParserLibraries() {
        try {
            // Worker script first, so pdf.js finds globalThis.pdfjsWorker and runs without a Web Worker
            await loadScript(this, PDFJS_WORKER);
            await loadScript(this, PDFJS_LIB);
            await loadScript(this, MAMMOTH_LIB);
            const pdfjsLib = window.pdfjsLib || globalThis.pdfjsLib;
            const pdfjsWorker = window.pdfjsWorker || globalThis.pdfjsWorker;
            if (pdfjsWorker && !globalThis.pdfjsWorker) {
                globalThis.pdfjsWorker = pdfjsWorker;
            }
            if (pdfjsLib?.GlobalWorkerOptions) {
                pdfjsLib.GlobalWorkerOptions.workerSrc = PDFJS_WORKER;
            }
            this.libsLoaded = true;
        } catch (error) {
            const msg = this.formatError(error, 'Unable to load PDF.js / Mammoth.js static resources.');
            console.error('Failed to load parser libraries:', msg);
            this.libsError = msg;
            this.showToast('Error', msg, 'error', 'sticky');
        }
    }

    get isInputDisabled() {
        return !this.libsLoaded || this.isLoading;
    }

    get isUploadDisabled() {
        return !this.libsLoaded || this.isLoading || !this.isConsentAccepted || !this.selectedFile;
    }

    // ---- Existing UI handlers ----

    // Handle change event
    handleTechnologyChange(event) {
        this.selectedTechnology = event.detail.value;
        console.log(':: this.selectedTechnology :: ' + this.selectedTechnology);
        if (this.selectedTechnology) {
            const filtered = this.jdOptions.filter(
                jd => jd.accId === this.selectedTechnology
            );
            this.filteredJdOptions = [{ label: 'Select Job Description', value: 'None' }, ...filtered];

        } else {
            this.filteredJdOptions = [{ label: 'Select Job Description', value: 'None' }, ...this.jdOptions];
        }
        console.log(':: this.filteredJdOptions :: ' + JSON.stringify(this.filteredJdOptions));
        this.disableJdDropdown = (this.selectedTechnology == 'None');
    }

    disableJdDropdown = true;

    handleJdChange(event) {
        this.selectedJd = event.detail.value;
    }

    handleClose() {
        this[NavigationMixin.Navigate]({
            type: 'standard__objectPage',
            attributes: {
                objectApiName: 'Techwize_HR360__Candidate__c',
                actionName: 'list'
            },
            state: {
                filterName: 'Recent'
            }
        });
    }

    // Store selected file; actual upload & processing runs on clicking the Upload button
    handleResumeFileChange(event) {
        const input = event.target;
        const file = input.files?.[0];
        if (!file) {
            this.selectedFile = null;
            this.selectedFileName = '';
            return;
        }
        if (file.size > MAX_FILE_BYTES) {
            this.showToast('Error', 'Resume is too large. Please upload a file smaller than 2 MB.', 'error');
            this.selectedFile = null;
            this.selectedFileName = '';
            this.resetFileInput(input);
            return;
        }
        this.selectedFile = file;
        this.selectedFileName = file.name;
    }

    handleConsentChange(event) {
        this.isConsentAccepted = event.target.checked;
    }

    // Upload button -> validate consent & selections -> extract text -> Create candidate + Generate Questions
    async handleUpload() {
        if (!this.isConsentAccepted) {
            this.showToast('Consent Required', 'Please agree to share the resume and data with LLM models before uploading.', 'error');
            return;
        }
        if (!this.selectedTechnology || this.selectedTechnology === 'None') {
            this.showToast('Required Field Missing', 'Please select a Technology Name before uploading the file.', 'error');
            return;
        }
        if (!this.selectedJd || this.selectedJd === 'None') {
            this.showToast('Required Field Missing', 'Please select a Job Description before uploading the file.', 'error');
            return;
        }
        if (!this.selectedFile) {
            this.showToast('Required Field Missing', 'Please choose a resume file before uploading.', 'error');
            return;
        }

        const file = this.selectedFile;
        const fileInput = this.template.querySelector('lightning-input[type="file"]');
        this.isLoading = true;

        try {
            const selectedTechnology = this.technologyOptions.find(acc => acc.value === this.selectedTechnology)?.label;

            // 1. Extract text + read the raw file as base64 (so Apex can store it on the candidate)
            const arrayBuffer = await file.arrayBuffer();
            const resumeText = await this.extractFileText(file, arrayBuffer);
            const fileBase64 = await this.toBase64(file);

            // 2. Create candidate, save file, generate questions
            const result = await createCandidateWithFile({
                fileName: file.name,
                fileBase64: fileBase64,
                resumeText: resumeText,
                selectedTechnology: selectedTechnology,
                jdId: this.selectedJd
            });

            console.log('result ***', result);
            if (result.status === 'success') {
                this.enableEmail = false;
                this.candidateId = result.candidateId;
                this.showToast('Success', 'Resume uploaded and questions saved successfully!', 'success');
                this[NavigationMixin.Navigate]({
                    type: 'standard__recordPage',
                    attributes: {
                        recordId: result.candidateId,
                        actionName: 'view'
                    }
                });
            }
        } catch (error) {
            console.error('Error:', error);
            const message = error?.body?.message || this.formatError(error, 'An unknown error occurred.');
            const isAiMismatch = message.startsWith('AI_MISMATCH::');
            const displayMessage = isAiMismatch ? message.replace('AI_MISMATCH::', '') : message;

            this.showToast(
                'Error',
                isAiMismatch ? 'Questions cannot be generated because: ' + displayMessage : displayMessage,
                'error',
                'sticky'
            );
        } finally {
            this.isLoading = false;
            this.selectedFile = null;
            this.selectedFileName = '';
            if (fileInput) {
                this.resetFileInput(fileInput);
            }
        }
    }

    resetFileInput(input) {
        try {
            input.value = null;
        } catch (e) {
            // ignore
        }
    }

    toBase64(file) {
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => {
                const dataUrl = String(reader.result || '');
                resolve(dataUrl.substring(dataUrl.indexOf(',') + 1));
            };
            reader.onerror = () => reject(new Error('Could not read the selected file.'));
            reader.readAsDataURL(file);
        });
    }

    // ---- Text extraction (from the standalone extractor) ----

    async extractFileText(file, arrayBuffer) {
        const ext = file.name.split('.').pop().toLowerCase();
        let text = '';

        if (ext === 'pdf') {
            const pdfState = { stage: 'initializing' };
            text = await this.withTimeout(
                this.extractTextFromPdf(arrayBuffer, pdfState),
                30000,
                () => `PDF text extraction timed out at stage: ${pdfState.stage}.`
            );
        } else if (ext === 'docx') {
            text = await this.withTimeout(
                this.extractTextFromDocx(arrayBuffer),
                30000,
                () => 'DOCX text extraction timed out.'
            );
        } else {
            throw new Error('Unsupported file type. Please upload a .pdf or .docx file.');
        }

        text = (text || '').replace(/ /g, ' ').replace(/[ \t]+/g, ' ').trim();
        if (!text) {
            throw new Error('No readable text found in the uploaded file. Please upload a text-based PDF or a .docx file.');
        }
        return text;
    }

    withTimeout(promise, timeoutMs, timeoutMessageOrFn) {
        let timeoutId;
        const timeoutPromise = new Promise((_, reject) => {
            timeoutId = setTimeout(() => {
                const msg = typeof timeoutMessageOrFn === 'function' ? timeoutMessageOrFn() : timeoutMessageOrFn;
                reject(new Error(msg));
            }, timeoutMs);
        });
        return Promise.race([promise, timeoutPromise]).finally(() => {
            clearTimeout(timeoutId);
        });
    }

    async extractTextFromPdf(arrayBuffer, pdfState = {}) {
        const pdfjsLib = window.pdfjsLib || globalThis.pdfjsLib;
        if (!pdfjsLib) {
            throw new Error('PDF.js library is not initialized.');
        }

        if (pdfjsLib.GlobalWorkerOptions && !pdfjsLib.GlobalWorkerOptions.workerSrc) {
            pdfjsLib.GlobalWorkerOptions.workerSrc = PDFJS_WORKER;
        }

        pdfState.stage = 'getDocument';
        const loadingTask = pdfjsLib.getDocument({
            data: new Uint8Array(arrayBuffer.slice(0)),
            disableWorker: true,
            isEvalSupported: false,
            disableFontFace: true
        });
        pdfState.stage = 'loadingTask.promise';
        const pdf = await loadingTask.promise;

        try {
            const pageTexts = [];
            for (let pageNum = 1; pageNum <= pdf.numPages; pageNum++) {
                pdfState.stage = `getPage(${pageNum}/${pdf.numPages})`;
                const page = await pdf.getPage(pageNum);
                pdfState.stage = `getTextContent(${pageNum}/${pdf.numPages})`;
                const content = await page.getTextContent();
                const items = content?.items || [];
                const textFromItems = items.map(item => item.str || '').join(' ').trim();
                if (textFromItems) {
                    pageTexts.push(textFromItems);
                } else {
                    pdfState.stage = `getOperatorList(${pageNum}/${pdf.numPages})`;
                    const opList = await page.getOperatorList();
                    const textFromOps = this.extractTextFromOperatorList(opList);
                    if (textFromOps) {
                        pageTexts.push(textFromOps);
                    }
                }
            }
            return pageTexts.join('\n').trim();
        } finally {
            if (typeof pdf?.destroy === 'function') {
                await pdf.destroy();
            } else if (typeof loadingTask?.destroy === 'function') {
                await loadingTask.destroy();
            }
        }
    }

    extractTextFromOperatorList(opList) {
        const fnArray = opList?.fnArray || [];
        const argsArray = opList?.argsArray || [];
        const parts = [];
        let currentLine = '';

        for (let i = 0; i < fnArray.length; i++) {
            const fn = fnArray[i];
            const args = argsArray[i];
            // 44: showText, 45: showSpacedText, 46: nextLineShowText, 47: nextLineSetSpacingShowText
            if (fn === 44 || fn === 45 || fn === 46 || fn === 47) {
                if (fn === 46 || fn === 47) {
                    if (currentLine.trim()) {
                        parts.push(currentLine.trim());
                    }
                    currentLine = '';
                }
                const glyphs = fn === 47 ? args?.[2] : args?.[0];
                if (Array.isArray(glyphs)) {
                    for (const glyph of glyphs) {
                        if (typeof glyph === 'object' && glyph !== null && glyph.unicode) {
                            currentLine += glyph.unicode;
                        } else if (typeof glyph === 'number' && glyph < -100) {
                            currentLine += ' ';
                        }
                    }
                }
            } else if (fn === 40 || fn === 41 || fn === 42 || fn === 43 || fn === 32) {
                // 40: moveText, 41: setLeadingMoveText, 42: setTextMatrix, 43: nextLine, 32: endText
                if (currentLine.trim()) {
                    parts.push(currentLine.trim());
                    currentLine = '';
                }
            }
        }
        if (currentLine.trim()) {
            parts.push(currentLine.trim());
        }
        return parts.join(' ').trim();
    }

    async extractTextFromDocx(arrayBuffer) {
        const mammoth = window.mammoth || globalThis.mammoth;
        if (!mammoth) {
            throw new Error('Mammoth.js library is not initialized.');
        }
        const result = await mammoth.extractRawText({ arrayBuffer });
        return result.value || '';
    }

    formatError(error, fallback) {
        if (!error) return fallback;
        if (typeof error === 'string') return error;
        const parts = [];
        if (error.name) parts.push(error.name);
        if (error.message) parts.push(error.message);
        if (error.details) parts.push(`Details: ${error.details}`);
        if (parts.length > 0) return parts.join(': ');
        try {
            const props = Object.getOwnPropertyNames(error);
            if (props.length > 0) {
                return JSON.stringify(error, props);
            }
        } catch (e) {
            // ignore serialization failure
        }
        return String(error) || fallback;
    }

    showToast(title, message, variant, mode = 'dismissible') {
        this.dispatchEvent(new ShowToastEvent({
            title,
            message,
            variant,
            mode
        }));
    }
}