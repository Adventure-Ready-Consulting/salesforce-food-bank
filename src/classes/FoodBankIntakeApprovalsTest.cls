@IsTest(SeeAllData=false)
private class FoodBankIntakeApprovalsTest {
    private static SObject intake(String first, String last, Boolean primary, Id parentId, String status) {
        SObject r = Schema.getGlobalDescribe().get('WCFB_Intake_Contact_Object_Import__c').newSObject();
        r.put('First_Name__c', first);
        r.put('Last_Name__c', last);
        r.put('Is_Primary_Applicant__c', primary);
        r.put('Intake_Status__c', status);
        r.put('Submission_Id__c', 'TEST-' + first + '-' + last);
        if (parentId != null) r.put('Primary_Contact__c', parentId);
        if (primary) r.put('Household_Size__c', 2);
        return r;
    }

    private static Id makeHousehold() {
        SObject parent = intake('Sample', 'Family', true, null, 'Pending');
        parent.put('Address__c', '123 Test St');
        parent.put('City__c', 'Seattle');
        parent.put('State__c', 'WA');
        parent.put('Zip_Code__c', '98101');
        insert parent;
        insert intake('Second', 'Family', false, (Id)parent.get('Id'), 'Pending');
        return (Id)parent.get('Id');
    }

    @IsTest static void invalidDecisionIsRejected() {
        try {
            FoodBankIntakeApprovals.decide(null, 'Approved');
            System.assert(false, 'Expected validation error');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('Invalid approval request'));
        }
    }

    @IsTest static void pendingGroupsPrimaryAndMembers() {
        Id parentId = makeHousehold();
        Test.startTest();
        List<FoodBankIntakeApprovals.IntakeGroup> groups = FoodBankIntakeApprovals.pending();
        Test.stopTest();
        System.assertEquals(1, groups.size(), 'One household, not two individual records');
        System.assertEquals(parentId, groups[0].id);
        System.assertEquals(2, groups[0].members.size());
        System.assertEquals(2, groups[0].householdSize);
        System.assert(groups[0].name.contains('Sample'));
    }

    @IsTest static void rejectSinglePersonHousehold() {
        SObject parent = intake('Single', 'Person', true, null, 'Pending');
        parent.put('Household_Size__c', 1);
        insert parent;
        Id parentId = (Id)parent.get('Id');
        Test.startTest();
        String outcome = FoodBankIntakeApprovals.decide(parentId, 'Rejected');
        Test.stopTest();
        System.assertEquals('Rejected', outcome);
        List<SObject> rows = Database.query('SELECT Intake_Status__c, Approved_Date__c, Approved_By__c FROM WCFB_Intake_Contact_Object_Import__c WHERE Id = :parentId');
        System.assertEquals(1, rows.size());
        System.assertEquals('Rejected', rows[0].get('Intake_Status__c'));
        System.assertEquals(Date.today(), rows[0].get('Approved_Date__c'));
        System.assertEquals(UserInfo.getUserId(), rows[0].get('Approved_By__c'));
        System.assertEquals(0, FoodBankIntakeApprovals.pending().size());
    }

    @IsTest static void rejectUpdatesWholeHousehold() {
        Id parentId = makeHousehold();
        Test.startTest();
        String outcome;
        try { outcome = FoodBankIntakeApprovals.decide(parentId, 'Rejected'); }
        catch (Exception e) { System.assert(false, 'REJECT DIAGNOSTIC: ' + e.getTypeName() + ': ' + e.getMessage()); }
        Test.stopTest();
        System.assertEquals('Rejected', outcome);
        List<SObject> rows = Database.query('SELECT Intake_Status__c FROM WCFB_Intake_Contact_Object_Import__c WHERE Id = :parentId OR Primary_Contact__c = :parentId');
        System.assertEquals(2, rows.size());
        for (SObject r : rows) System.assertEquals('Rejected', r.get('Intake_Status__c'));
        System.assertEquals(0, FoodBankIntakeApprovals.pending().size());
    }

    @IsTest static void approveCreatesAccountContactsAndAudit() {
        Id parentId = makeHousehold();
        Test.startTest();
        String outcome;
        try { outcome = FoodBankIntakeApprovals.decide(parentId, 'Approved'); }
        catch (Exception e) { System.assert(false, 'APPROVE DIAGNOSTIC: ' + e.getTypeName() + ': ' + e.getMessage()); }
        Test.stopTest();
        System.assertEquals('Approved', outcome);
        List<SObject> rows = Database.query('SELECT Intake_Status__c, Approved_Date__c, Approved_By__c, Salesforce_Contact__c FROM WCFB_Intake_Contact_Object_Import__c WHERE Id = :parentId OR Primary_Contact__c = :parentId');
        System.assertEquals(2, rows.size());
        Set<Id> contactIds = new Set<Id>();
        for (SObject r : rows) {
            System.assertEquals('Approved', r.get('Intake_Status__c'));
            System.assertEquals(Date.today(), r.get('Approved_Date__c'));
            System.assertEquals(UserInfo.getUserId(), r.get('Approved_By__c'));
            System.assertNotEquals(null, r.get('Salesforce_Contact__c'));
            contactIds.add((Id)r.get('Salesforce_Contact__c'));
        }
        List<Contact> contacts = [SELECT Id, AccountId FROM Contact WHERE Id IN :contactIds];
        System.assertEquals(2, contacts.size());
        System.assertNotEquals(null, contacts[0].AccountId);
        System.assertEquals(contacts[0].AccountId, contacts[1].AccountId);
        Account household = [SELECT RecordType.DeveloperName, Source__c FROM Account WHERE Id = :contacts[0].AccountId];
        System.assertEquals('HH_Account', household.RecordType.DeveloperName);
        System.assertEquals('Intake Web App', household.Source__c);
        System.assertEquals(0, FoodBankIntakeApprovals.pending().size());
    }

    @IsTest static void cannotProcessHouseholdTwice() {
        Id parentId = makeHousehold();
        try { FoodBankIntakeApprovals.decide(parentId, 'Rejected'); }
        catch (Exception e) { System.assert(false, 'REJECT FIRST DIAGNOSTIC: ' + e.getTypeName() + ': ' + e.getMessage()); }
        Test.startTest();
        try {
            FoodBankIntakeApprovals.decide(parentId, 'Approved');
            System.assert(false, 'Expected stale approval rejection');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('no longer pending'), 'UNEXPECTED ERROR: ' + e.getMessage());
        }
        Test.stopTest();
    }

    @IsTest static void cannotApproveWhenMemberNotPending() {
        Id parentId = makeHousehold();
        List<SObject> children = Database.query('SELECT Id, Intake_Status__c FROM WCFB_Intake_Contact_Object_Import__c WHERE Primary_Contact__c = :parentId');
        children[0].put('Intake_Status__c', 'Rejected');
        update children;
        Test.startTest();
        try {
            FoodBankIntakeApprovals.decide(parentId, 'Approved');
            System.assert(false, 'Expected member status rejection');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('no longer pending'), 'UNEXPECTED ERROR: ' + e.getMessage());
        }
        Test.stopTest();
    }

    private static Account existingHousehold() {
        Id householdType = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('HH_Account').getRecordTypeId();
        Account household = new Account(Name = 'Existing Household', RecordTypeId = householdType);
        insert household;
        return household;
    }

    @IsTest static void suggestionsRequireCompleteIdentityFromAnyMember() {
        Date birthday = Date.newInstance(2012, 6, 15);
        SObject primary = intake('Parent', 'Sample', true, null, 'Pending');
        insert primary;
        Id primaryId = (Id)primary.get('Id');
        SObject child = intake('Child', 'Different', false, primaryId, 'Pending');
        child.put('Birthdate__c', birthday);
        insert child;
        SObject sibling = intake('Sibling', 'Sample', false, primaryId, 'Pending');
        sibling.put('Birthdate__c', birthday.addDays(1));
        insert sibling;

        Account candidate = existingHousehold();
        Account unrelated = existingHousehold();
        insert new List<Contact>{
            new Contact(AccountId = candidate.Id, FirstName = 'Child', LastName = 'Different', Birthdate = birthday),
            new Contact(AccountId = candidate.Id, FirstName = 'Other', LastName = 'Different'),
            new Contact(AccountId = unrelated.Id, FirstName = 'Child', LastName = 'Sample', Birthdate = birthday),
            new Contact(AccountId = unrelated.Id, FirstName = 'Child', LastName = 'Different', Birthdate = birthday.addDays(1)),
            new Contact(AccountId = unrelated.Id, FirstName = 'Child', LastName = 'Different'),
            new Contact(AccountId = unrelated.Id, FirstName = 'Parent', LastName = 'Sample', Birthdate = birthday)
        };

        Test.startTest();
        List<FoodBankIntakeApprovals.DuplicateHousehold> matches = FoodBankService.findIntakeDuplicates(primaryId);
        Test.stopTest();
        System.assertEquals(1, matches.size());
        System.assertEquals(candidate.Id, matches[0].id);
        System.assertEquals(2, matches[0].members.size());
        System.assertEquals(1, matches[0].exactMatches);
        System.assertEquals(1, matches[0].suggestedMatches.size());
        System.assert(matches[0].suggestedMatches.values().contains(child.Id));
    }

    @IsTest static void mergeUpdatesOnlyCompleteMatchesAndLinksEveryIntake() {
        Date birthday = Date.newInstance(1983, 1, 20);
        Account household = existingHousehold();
        Contact exact = new Contact(AccountId = household.Id, FirstName = 'Alex', LastName = 'Merged',
            Birthdate = birthday, Email = 'old@example.com', Phone = '206-555-0101');
        Contact noIntakeDob = new Contact(AccountId = household.Id, FirstName = 'Casey', LastName = 'Merged', Birthdate = birthday);
        Contact noContactDob = new Contact(AccountId = household.Id, FirstName = 'Drew', LastName = 'Merged');
        Contact differentDob = new Contact(AccountId = household.Id, FirstName = 'Lee', LastName = 'Merged', Birthdate = birthday.addDays(1));
        insert new List<Contact>{exact, noIntakeDob, noContactDob, differentDob};

        SObject primary = intake('ALEX', 'Merged', true, null, 'Pending');
        primary.put('Birthdate__c', birthday);
        primary.put('Email__c', 'updated@example.com');
        primary.put('Address__c', '42 Test Street');
        primary.put('Household_Size__c', 4);
        insert primary;
        Id primaryId = (Id)primary.get('Id');
        SObject casey = intake('Casey', 'Merged', false, primaryId, 'Pending');
        SObject drew = intake('Drew', 'Merged', false, primaryId, 'Pending');
        drew.put('Birthdate__c', birthday);
        SObject lee = intake('Lee', 'Merged', false, primaryId, 'Pending');
        lee.put('Birthdate__c', birthday);
        insert new List<SObject>{casey, drew, lee};

        Test.startTest();
        List<FoodBankIntakeApprovals.DuplicateHousehold> matches = FoodBankIntakeApprovals.findDuplicates(primaryId);
        System.assertEquals(1, matches[0].exactMatches);
        System.assertEquals('Approved', FoodBankService.mergeIntakeHousehold(primaryId, household.Id));
        Test.stopTest();

        Map<Id, Contact> contacts = new Map<Id, Contact>([
            SELECT Id, FirstName, LastName, Birthdate, Email, Phone, MailingStreet FROM Contact WHERE AccountId = :household.Id
        ]);
        System.assertEquals(7, contacts.size());
        System.assert(contacts.get(exact.Id).FirstName.equals('Alex'), 'The stored name casing is preserved.');
        System.assertEquals(birthday, contacts.get(exact.Id).Birthdate);
        System.assertEquals('updated@example.com', contacts.get(exact.Id).Email);
        System.assertEquals('206-555-0101', contacts.get(exact.Id).Phone, 'Blank intake fields preserve existing data.');
        System.assertEquals('42 Test Street', contacts.get(exact.Id).MailingStreet);
        Set<Id> existingNonmatches = new Set<Id>{noIntakeDob.Id, noContactDob.Id, differentDob.Id};
        for (SObject row : Database.query('SELECT Id, Salesforce_Contact__c, Intake_Status__c, Approved_By__c' +
            ' FROM WCFB_Intake_Contact_Object_Import__c WHERE Id = :primaryId OR Primary_Contact__c = :primaryId')) {
            Id linkedId = (Id)row.get('Salesforce_Contact__c');
            System.assertEquals('Approved', row.get('Intake_Status__c'));
            System.assertEquals(UserInfo.getUserId(), row.get('Approved_By__c'));
            System.assert(contacts.containsKey(linkedId));
            if (row.Id == primaryId) System.assertEquals(exact.Id, linkedId);
            else System.assert(!existingNonmatches.contains(linkedId));
        }
    }

    @IsTest static void manualMatchesLinkExistingContactsAndLeaveUnassignedMembersToInsert() {
        Date birthday = Date.newInstance(1983, 1, 20);
        Account household = existingHousehold();
        Contact exact = new Contact(AccountId = household.Id, FirstName = 'Alex', LastName = 'Assigned', Birthdate = birthday);
        Contact manual = new Contact(AccountId = household.Id, FirstName = 'Drew', LastName = 'Assigned');
        Account otherHousehold = existingHousehold();
        Contact other = new Contact(AccountId = otherHousehold.Id, FirstName = 'Other', LastName = 'Assigned');
        insert new List<Contact>{exact, manual, other};

        SObject primary = intake('Alex', 'Assigned', true, null, 'Pending');
        primary.put('Birthdate__c', birthday);
        insert primary;
        SObject selected = intake('Andrew', 'Assigned', false, primary.Id, 'Pending');
        selected.put('Birthdate__c', birthday.addYears(5));
        selected.put('Phone__c', '206-555-0133');
        SObject unassigned = intake('Casey', 'Assigned', false, primary.Id, 'Pending');
        insert new List<SObject>{selected, unassigned};

        Test.startTest();
        Map<Id, Id> defaults = FoodBankService.findIntakeDuplicates(primary.Id)[0].suggestedMatches;
        System.assertEquals(new Map<Id, Id>{exact.Id => primary.Id}, defaults);
        try {
            FoodBankIntakeApprovals.mergeIntoHousehold(primary.Id, household.Id, new Map<Id, Id>{other.Id => selected.Id});
            System.assert(false, 'A Contact in another Account must be rejected.');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('no longer part of this household or intake'));
        }
        try {
            FoodBankIntakeApprovals.mergeIntoHousehold(primary.Id, household.Id,
                new Map<Id, Id>{exact.Id => primary.Id, manual.Id => primary.Id});
            System.assert(false, 'Assigning one intake member twice must be rejected.');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('Select each intake member at most once'));
        }
        defaults.put(manual.Id, selected.Id);
        System.assertEquals('Approved', FoodBankService.mergeIntakeWithMatches(primary.Id, household.Id, JSON.serialize(defaults)));
        Test.stopTest();

        Contact updated = [SELECT FirstName, LastName, Birthdate, Phone FROM Contact WHERE Id = :manual.Id];
        System.assertEquals('Drew', updated.FirstName);
        System.assertEquals('Assigned', updated.LastName);
        System.assertEquals(null, updated.Birthdate, 'Manual selection preserves the stored DOB.');
        System.assertEquals('206-555-0133', updated.Phone);
        System.assertEquals(3, [SELECT COUNT() FROM Contact WHERE AccountId = :household.Id]);
        Id manualIntakeId = selected.Id;
        SObject approved = Database.query('SELECT Salesforce_Contact__c FROM WCFB_Intake_Contact_Object_Import__c WHERE Id = :manualIntakeId');
        System.assertEquals(manual.Id, approved.get('Salesforce_Contact__c'));
    }

    @IsTest static void householdWithoutExactMatchCannotBeUsedAsMergeTarget() {
        Id primaryId = makeHousehold();
        Account household = existingHousehold();
        insert new Contact(AccountId = household.Id, FirstName = 'Sample', LastName = 'Family', Birthdate = Date.newInstance(1983, 1, 20));
        Test.startTest();
        System.assertEquals(0, FoodBankIntakeApprovals.findDuplicates(primaryId).size(), 'The intake has no DOBs.');
        try {
            FoodBankIntakeApprovals.mergeIntoHousehold(primaryId, household.Id);
            System.assert(false, 'Expected the merge to reject a household without a full identity match.');
        } catch (FoodBankIntakeApprovals.ApprovalException e) {
            System.assert(e.getMessage().contains('matching first name, last name, and birthdate'));
        }
        Test.stopTest();
        System.assertEquals(1, [SELECT COUNT() FROM Contact WHERE AccountId = :household.Id]);
        System.assertEquals(1, FoodBankIntakeApprovals.pending().size());
    }
}
