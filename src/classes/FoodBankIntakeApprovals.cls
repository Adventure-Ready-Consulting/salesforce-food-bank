public with sharing class FoodBankIntakeApprovals {
    public class ApprovalException extends Exception {}
    private static final String OBJECT_NAME = 'WCFB_Intake_Contact_Object_Import__c';
    private static final String FIELDS = 'Id, First_Name__c, Last_Name__c, Preferred_Name__c, Birthdate__c, Gender_Identity__c, Race_Ethnicity__c, Email__c, Phone__c, Address__c, City__c, State__c, Zip_Code__c, Household_Size__c, Is_Primary_Applicant__c, Primary_Contact__c, Submission_Id__c, Intake_Status__c, Submitted_Date__c, Language_Spoken__c, Dietary_Restrictions__c, Active_Duty_Military__c, Veteran__c, Has_Disability__c, Staff_Notes__c';
    private static final String MERGE_FIELDS = ', Language_Other__c, Dietary_Other__c';
    public class IntakeGroup {
        public Id id {get;set;}
        public String name {get;set;}
        public Datetime submitted {get;set;}
        public Integer householdSize {get;set;}
        public List<SObject> members {get;set;}
    }
    public class DuplicateHousehold {
        public Id id {get;set;}
        public String name {get;set;}
        public String billingStreet {get;set;}
        public String billingCity {get;set;}
        public String billingPostalCode {get;set;}
        public Integer exactMatches {get;set;}
        public List<Contact> members {get;set;}
        public Map<Id, Id> suggestedMatches {get;set;}
    }
    private static void authorize() {
        if (!Schema.sObjectType.Account.isCreateable() || !Schema.sObjectType.Contact.isCreateable() ||
            !Schema.getGlobalDescribe().get(OBJECT_NAME).getDescribe().isUpdateable()) {
            throw new ApprovalException('You do not have intake approval permissions.');
        }
    }
    @RemoteAction
    public static List<IntakeGroup> pending() {
        authorize();
        List<SObject> records = Database.query('SELECT ' + FIELDS + ' FROM ' + OBJECT_NAME +
            ' WHERE Intake_Status__c = \'Pending\' ORDER BY Submitted_Date__c DESC NULLS LAST LIMIT 2000');
        Map<Id, IntakeGroup> groups = new Map<Id, IntakeGroup>();
        List<Id> orderIds = new List<Id>();
        for (SObject r : records) {
            Id parent = (Id)r.get('Primary_Contact__c');
            if (parent != null || r.get('Is_Primary_Applicant__c') != true) continue;
            IntakeGroup g = new IntakeGroup();
            g.id = (Id)r.get('Id');
            g.name = String.valueOf(r.get('First_Name__c')) + ' ' + String.valueOf(r.get('Last_Name__c'));
            g.submitted = (Datetime)r.get('Submitted_Date__c');
            Decimal sizeValue = (Decimal)r.get('Household_Size__c');
            g.householdSize = sizeValue == null ? 1 : sizeValue.intValue();
            g.members = new List<SObject>{r};
            groups.put(g.id, g);
            orderIds.add(g.id);
        }
        for (SObject r : records) {
            Id parent = (Id)r.get('Primary_Contact__c');
            if (parent != null && groups.containsKey(parent)) groups.get(parent).members.add(r);
        }
        List<IntakeGroup> result = new List<IntakeGroup>();
        for (Id id : orderIds) result.add(groups.get(id));
        return result;
    }
    @RemoteAction
    public static String decide(Id primaryId, String decision) {
        authorize();
        if (primaryId == null || (decision != 'Approved' && decision != 'Rejected')) throw new ApprovalException('Invalid approval request.');
        return processDecision(primaryId, decision, null, null);
    }

    public static List<DuplicateHousehold> findDuplicates(Id primaryId) {
        authorize();
        Set<String> firstNames = new Set<String>();
        Set<String> lastNames = new Set<String>();
        Set<Date> birthdates = new Set<Date>();
        Map<String, Id> intakeIdsByIdentity = new Map<String, Id>();
        for (SObject member : loadPendingHousehold(primaryId, false, false)) {
            String first = (String)member.get('First_Name__c');
            String last = (String)member.get('Last_Name__c');
            Date birthdate = (Date)member.get('Birthdate__c');
            String identity = identityKey(nameKey(first, last), birthdate);
            if (identity == null) continue;
            firstNames.add(first.trim());
            lastNames.add(last.trim());
            birthdates.add(birthdate);
            intakeIdsByIdentity.put(identity, intakeIdsByIdentity.containsKey(identity) ? null : member.Id);
        }

        List<DuplicateHousehold> result = new List<DuplicateHousehold>();
        if (intakeIdsByIdentity.isEmpty()) return result;
        Map<Id, DuplicateHousehold> candidates = new Map<Id, DuplicateHousehold>();
        Map<Id, Map<String, Id>> contactIdsByAccount = new Map<Id, Map<String, Id>>();
        for (Contact contact : [
            SELECT Id, AccountId, FirstName, LastName, Birthdate FROM Contact
            WHERE Account.RecordType.DeveloperName = 'HH_Account'
            AND FirstName IN :firstNames AND LastName IN :lastNames AND Birthdate IN :birthdates WITH USER_MODE
        ]) {
            String identity = identityKey(nameKey(contact.FirstName, contact.LastName), contact.Birthdate);
            if (!intakeIdsByIdentity.containsKey(identity)) continue;
            if (!candidates.containsKey(contact.AccountId)) {
                DuplicateHousehold candidate = new DuplicateHousehold();
                candidate.exactMatches = 0;
                candidate.members = new List<Contact>();
                candidate.suggestedMatches = new Map<Id, Id>();
                candidates.put(contact.AccountId, candidate);
                contactIdsByAccount.put(contact.AccountId, new Map<String, Id>());
            }
            candidates.get(contact.AccountId).exactMatches++;
            Map<String, Id> contactIds = contactIdsByAccount.get(contact.AccountId);
            contactIds.put(identity, contactIds.containsKey(identity) ? null : contact.Id);
        }

        if (candidates.isEmpty()) return result;
        Set<Id> accountIds = candidates.keySet();
        for (Account account : [
            SELECT Id, Name, BillingStreet, BillingCity, BillingPostalCode FROM Account
            WHERE Id IN :accountIds WITH USER_MODE ORDER BY Name, Id
        ]) {
            DuplicateHousehold candidate = candidates.get(account.Id);
            candidate.id = account.Id;
            candidate.name = account.Name;
            candidate.billingStreet = account.BillingStreet;
            candidate.billingCity = account.BillingCity;
            candidate.billingPostalCode = account.BillingPostalCode;
            Map<String, Id> contactIds = contactIdsByAccount.get(account.Id);
            for (String identity : contactIds.keySet()) {
                Id contactId = contactIds.get(identity);
                Id intakeId = intakeIdsByIdentity.get(identity);
                if (contactId != null && intakeId != null) candidate.suggestedMatches.put(contactId, intakeId);
            }
            result.add(candidate);
        }
        for (Contact contact : [
            SELECT Id, AccountId, FirstName, LastName, Birthdate FROM Contact
            WHERE AccountId IN :accountIds WITH USER_MODE ORDER BY LastName, FirstName, Id
        ]) {
            candidates.get(contact.AccountId).members.add(contact);
        }
        return result;
    }

    public static String mergeIntoHousehold(Id primaryId, Id accountId) {
        return mergeIntoHousehold(primaryId, accountId, null);
    }

    public static String mergeIntoHousehold(Id primaryId, Id accountId, Map<Id, Id> assignments) {
        authorize();
        if (primaryId == null || accountId == null || !Schema.sObjectType.Contact.isUpdateable()) {
            throw new ApprovalException('You need permission to edit contacts and a valid household to merge.');
        }
        return processDecision(primaryId, 'Approved', accountId, assignments);
    }

    private static List<SObject> loadPendingHousehold(Id primaryId, Boolean lockRecords, Boolean mergeDetails) {
        String lockClause = lockRecords ? ' FOR UPDATE' : '';
        String fields = FIELDS + (mergeDetails ? MERGE_FIELDS : '');
        List<SObject> parents = Database.query('SELECT ' + fields + ' FROM ' + OBJECT_NAME +
            ' WHERE Id = :primaryId' + lockClause);
        if (parents.size() != 1 || parents[0].get('Is_Primary_Applicant__c') != true ||
            parents[0].get('Primary_Contact__c') != null || parents[0].get('Intake_Status__c') != 'Pending') {
            throw new ApprovalException('This household is no longer pending. Refresh the list.');
        }
        List<SObject> members = new List<SObject>{parents[0]};
        members.addAll(Database.query('SELECT ' + fields + ' FROM ' + OBJECT_NAME +
            ' WHERE Primary_Contact__c = :primaryId' + lockClause));
        for (SObject member : members) {
            if (member.get('Intake_Status__c') != 'Pending') {
                throw new ApprovalException('A household member is no longer pending.');
            }
        }
        return members;
    }

    private static String processDecision(Id primaryId, String decision, Id accountId, Map<Id, Id> assignments) {
        Savepoint sp = Database.setSavepoint();
        try {
            List<SObject> members = loadPendingHousehold(primaryId, true, accountId != null);
            SObject primary = members[0];
            if (decision == 'Rejected') {
                // Rejection only closes the intake request. Do not create an Account or Contacts.
                // Update minimal records to avoid writing unrelated imported fields.
                List<SObject> rejected = new List<SObject>();
                for (SObject r : members) {
                    SObject change = Schema.getGlobalDescribe().get(OBJECT_NAME).newSObject((Id)r.get('Id'));
                    change.put('Intake_Status__c', 'Rejected');
                    change.put('Approved_Date__c', Date.today());
                    change.put('Approved_By__c', UserInfo.getUserId());
                    rejected.add(change);
                }
                update rejected;
                return 'Rejected';
            }
            if (accountId != null) {
                mergeContacts(accountId, members, assignments);
            } else {
                List<RecordType> householdRecordTypes = [
                    SELECT Id FROM RecordType
                    WHERE SobjectType = 'Account' AND DeveloperName = 'HH_Account'
                    LIMIT 1
                ];
                if (householdRecordTypes.isEmpty()) {
                    throw new ApprovalException('Household Account record type HH_Account was not found.');
                }
                Account hh = new Account(Name = 'REPLACE', RecordTypeId = householdRecordTypes[0].Id,
                    Source__c = 'Intake Web App', BillingStreet = (String)primary.get('Address__c'),
                    BillingCity = (String)primary.get('City__c'), BillingState = (String)primary.get('State__c'),
                    BillingPostalCode = (String)primary.get('Zip_Code__c'));
                insert hh;
                List<Contact> contacts = new List<Contact>();
                for (SObject r : members) {
                    Contact c = new Contact(AccountId = hh.Id, FirstName = (String)r.get('First_Name__c'),
                        LastName = (String)r.get('Last_Name__c'), Birthdate = (Date)r.get('Birthdate__c'),
                        MailingStreet = hh.BillingStreet, MailingCity = hh.BillingCity,
                        MailingState = hh.BillingState, MailingPostalCode = hh.BillingPostalCode);
                    if (r == primary) {
                        c.Email = (String)r.get('Email__c');
                        c.Phone = (String)r.get('Phone__c');
                    }
                    contacts.add(c);
                }
                insert contacts;
                for (Integer i = 0; i < members.size(); i++) members[i].put('Salesforce_Contact__c', contacts[i].Id);
            }
            List<SObject> approved = new List<SObject>();
            for (SObject r : members) {
                SObject change = r.getSObjectType().newSObject((Id)r.get('Id'));
                change.put('Salesforce_Contact__c', r.get('Salesforce_Contact__c'));
                change.put('Intake_Status__c', 'Approved');
                change.put('Approved_Date__c', Date.today());
                change.put('Approved_By__c', UserInfo.getUserId());
                approved.add(change);
            }
            if (accountId == null) update approved;
            else Database.update(approved, AccessLevel.USER_MODE);
            return decision;
        } catch (Exception e) {
            Database.rollback(sp);
            System.debug(LoggingLevel.ERROR, 'Intake approval failed: ' + e.getTypeName() + ': ' + e.getMessage() + ' | ' + e.getStackTraceString());
            throw new ApprovalException(e.getTypeName() + ': ' + e.getMessage());
        }
    }

    private static void mergeContacts(Id accountId, List<SObject> members, Map<Id, Id> assignments) {
        List<Account> accounts = [
            SELECT Id FROM Account WHERE Id = :accountId AND RecordType.DeveloperName = 'HH_Account'
            WITH USER_MODE FOR UPDATE
        ];
        if (accounts.isEmpty()) throw new ApprovalException('The selected Household Account is unavailable.');

        Map<String, List<Id>> contactIdsByIdentity = new Map<String, List<Id>>();
        Set<Id> householdContactIds = new Set<Id>();
        for (Contact contact : [
            SELECT Id, FirstName, LastName, Birthdate FROM Contact WHERE AccountId = :accountId
            WITH USER_MODE FOR UPDATE
        ]) {
            householdContactIds.add(contact.Id);
            String identity = identityKey(nameKey(contact.FirstName, contact.LastName), contact.Birthdate);
            if (identity == null) continue;
            if (!contactIdsByIdentity.containsKey(identity)) contactIdsByIdentity.put(identity, new List<Id>());
            contactIdsByIdentity.get(identity).add(contact.Id);
        }
        Map<Id, Id> contactByIntake = new Map<Id, Id>();
        if (assignments != null) {
            Set<Id> intakeIds = new Map<Id, SObject>(members).keySet();
            for (Id contactId : assignments.keySet()) {
                Id intakeId = assignments.get(contactId);
                if (!householdContactIds.contains(contactId) || !intakeIds.contains(intakeId)) {
                    throw new ApprovalException('A selected match is no longer part of this household or intake. Refresh the list.');
                }
                if (contactByIntake.containsKey(intakeId)) {
                    throw new ApprovalException('Select each intake member at most once.');
                }
                contactByIntake.put(intakeId, contactId);
            }
        }
        List<Contact> inserts = new List<Contact>();
        Map<Id, Contact> updates = new Map<Id, Contact>();
        List<Contact> linkedContacts = new List<Contact>();
        Boolean hasExactMatch = false;
        for (SObject member : members) {
            String first = (String)member.get('First_Name__c');
            String last = (String)member.get('Last_Name__c');
            Date birthdate = (Date)member.get('Birthdate__c');
            List<Id> matches = contactIdsByIdentity.get(identityKey(nameKey(first, last), birthdate));
            hasExactMatch = hasExactMatch || matches != null;
            Id contactId = contactByIntake.get(member.Id);
            if (assignments == null && matches != null) {
                if (matches.size() > 1 || updates.containsKey(matches[0])) {
                    throw new ApprovalException('More than one member or contact has the same name and birthdate. Review those records before merging.');
                }
                contactId = matches[0];
            }
            Contact contact;
            if (contactId == null) {
                contact = new Contact(AccountId = accountId, FirstName = first, LastName = last, Birthdate = birthdate);
                inserts.add(contact);
            } else {
                contact = new Contact(Id = contactId);
                updates.put(contact.Id, contact);
            }
            copyIntakeDetails(contact, member, members[0]);
            linkedContacts.add(contact);
        }
        if (!hasExactMatch) {
            throw new ApprovalException('The selected household no longer has a contact with matching first name, last name, and birthdate. Refresh the list.');
        }
        List<Contact> contactChanges = new List<Contact>();
        for (Contact contact : updates.values()) {
            if (contact.getPopulatedFieldsAsMap().size() > 1) contactChanges.add(contact);
        }
        if (!contactChanges.isEmpty()) Database.update(contactChanges, AccessLevel.USER_MODE);
        if (!inserts.isEmpty()) Database.insert(inserts, AccessLevel.USER_MODE);
        for (Integer i = 0; i < members.size(); i++) members[i].put('Salesforce_Contact__c', linkedContacts[i].Id);
    }

    private static String nameKey(String first, String last) {
        if (String.isBlank(first) || String.isBlank(last)) return null;
        String normalizedFirst = first.trim().toLowerCase();
        return normalizedFirst.length() + ':' + normalizedFirst + last.trim().toLowerCase();
    }

    private static String identityKey(String key, Date birthdate) {
        return key == null || birthdate == null ? null : key + ':' + String.valueOf(birthdate);
    }

    private static void copyIntakeDetails(Contact contact, SObject member, SObject primary) {
        copyValue(contact, 'Email', member.get('Email__c'));
        copyValue(contact, 'Phone', member.get('Phone__c'));
        copyValue(contact, 'Gender__c', member.get('Gender_Identity__c'));
        copyValue(contact, 'Race__c', member.get('Race_Ethnicity__c'));
        List<String> languages = new List<String>();
        for (String field : new List<String>{'Language_Spoken__c', 'Language_Other__c'}) {
            String value = (String)member.get(field);
            if (String.isNotBlank(value)) languages.add(value);
        }
        copyValue(contact, 'Language__c', String.join(languages, '; '));
        if (String.isNotBlank((String)member.get('Dietary_Restrictions__c')) ||
            String.isNotBlank((String)member.get('Dietary_Other__c'))) copyValue(contact, 'Special_Diet__c', true);
        if (member.get('Has_Disability__c') == true) copyValue(contact, 'Is_Disabled__c', true);
        if (member.get('Active_Duty_Military__c') == true) copyValue(contact, 'Survey_Military_Served_Active_Duty__c', 'Yes');
        if (member.get('Active_Duty_Military__c') == true || member.get('Veteran__c') == true) {
            copyValue(contact, 'Survey_Military_Served__c', 'Yes');
        }

        String street = (String)primary.get('Address__c');
        String city = (String)primary.get('City__c');
        String postalCode = (String)primary.get('Zip_Code__c');
        String state = (String)primary.get('State__c');
        copyValue(contact, 'MailingStreet', street);
        copyValue(contact, 'MailingCity', city);
        copyValue(contact, 'MailingPostalCode', postalCode);
        // The web form defaults to WA even when no address was entered.
        if (state != 'WA' || String.isNotBlank(street) || String.isNotBlank(city) || String.isNotBlank(postalCode)) {
            copyValue(contact, 'MailingState', state);
        }
    }

    private static final Map<String, Schema.SObjectField> CONTACT_FIELDS = Schema.SObjectType.Contact.fields.getMap();

    private static void copyValue(Contact contact, String field, Object value) {
        if (value == null || !CONTACT_FIELDS.containsKey(field)) return;
        Schema.DescribeFieldResult metadata = CONTACT_FIELDS.get(field).getDescribe();
        if (value instanceof String) {
            String text = (String)value;
            if (String.isBlank(text) || text.length() > metadata.getLength()) return;
            if (metadata.getType() == Schema.DisplayType.Picklist) {
                for (Schema.PicklistEntry option : metadata.getPicklistValues()) {
                    if (option.isActive() && option.getValue().equals(text)) {
                        contact.put(field, value);
                        return;
                    }
                }
                return;
            }
        }
        contact.put(field, value);
    }
}
