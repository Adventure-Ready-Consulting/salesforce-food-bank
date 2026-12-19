import { LightningElement, api } from 'lwc';
import present from '@salesforce/apex/ContactIdMaskController.present';
import replaceNumber from '@salesforce/apex/ContactIdMaskController.replaceNumber';
import allowed from '@salesforce/customPermission/Replace_Contact_ID';
export default class ContactIdMask extends LightningElement {
    id;
    mask = '';
    message = '';
    editing = false;
    busy = false;
    permitted = allowed;
    @api get recordId() { return this.id; }
    set recordId(id) {
        if (this.editing) this.cancel();
        this.message = "";
        this.id = id;
        this.mask = '';
        if (id) this.load(id);
    }
    async load(id) {
        try {
            const found = await present({contactId:id});
            if (id === this.id) this.mask = found ? '****' : '';
        } catch {
            if (id === this.id) this.message = 'Unable to check ID status.';
        }
    }
    start() { this.message = ''; this.editing = true; }
    cancel() {
        const input = this.template.querySelector('input');
        if (input) input.value = '';
        this.message = '';
        this.editing = false;
    }
    async save() {
        if (this.busy) return;
        const input = this.template.querySelector('input');
        const replacement = input.value.trim();
        if (!replacement) { this.cancel(); return; }
        if (replacement.includes('*') || replacement.length > 100) {
            this.message = 'Enter a valid ID without asterisks.';
            return;
        }
        const contactId = this.id;
        this.busy = true;
        try {
            await replaceNumber({contactId, replacement});
            if (this.id === contactId) {
                this.cancel();
                this.mask = '****';
                this.message = 'ID updated.';
            }
        } catch {
            if (this.id === contactId) this.message = 'Update failed. Check edit access and try again.';
        } finally { this.busy = false; }
    }
}
