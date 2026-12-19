@IsTest
private class ContactIdMaskTest {
    private static Account household() {
        Account h = new Account(Name='Mask test', Inactive__c=false);
        insert h;
        return h;
    }
    private static Contact makeMember(Id house) {
        Contact c = new Contact(LastName='MaskTest', AccountId=house,
            Birthdate=Date.today().addYears(-35), Id_Number__c='TEST-OLD');
        insert c;
        return c;
    }
    private static String stored(Id memberId) {
        return [SELECT Id_Number__c FROM Contact WHERE Id=:memberId].Id_Number__c;
    }
    @IsTest static void maskAndPreserve() {
        Account h = household();
        Contact c = makeMember(h.Id);
        Account detail = FoodBankService.getHouseholdDetail(h.Id);
        System.assertEquals('****',detail.Contacts[0].Id_Number__c);
        System.assert(!JSON.serialize(detail).contains('TEST-OLD'));
        Test.setFixedSearchResults(new List<Id>{c.Id});
        List<FoodBankService.ClientHousehold> results = FoodBankService.queryHouseholds('MaskTest');
        System.assertEquals(1,results.size());
        System.assert(results[0].value.contains('****'));
        System.assert(!JSON.serialize(results).contains('TEST-OLD'));
        for (String keep : new List<String>{null, '  ', '****'}) {
            Contact change = new Contact(Id=c.Id, LastName='MaskTest',Id_Number__c=keep);
            FoodBankService.saveHouseholdMembers(h.Id,new List<Contact>{change});
            System.assertEquals('TEST-OLD',stored(c.Id));
        }
        ContactIdMaskController.replaceNumber(c.Id,' ');
        Boolean rejected=false;
        try { ContactIdMaskController.replaceNumber(c.Id,'****'); }
        catch (AuraHandledException expected) { rejected=true; }
        System.assert(rejected);
        System.assertEquals('TEST-OLD',stored(c.Id));
    }
    @IsTest static void permissionAndReplacement() {
        User worker = new User(Alias='idtest',LastName='MaskTest',
            Email='idtest@example.invalid',Username='idtest'+UserInfo.getOrganizationId()+DateTime.now().getTime()+'@example.invalid',
            TimeZoneSidKey='America/Los_Angeles',LocaleSidKey='en_US',LanguageLocaleKey='en_US',
            EmailEncodingKey='UTF-8',ProfileId=UserInfo.getProfileId());
        insert worker;
        System.runAs(worker) {
            Account h = household();
            Contact c = makeMember(h.Id);
            if (!ContactIdMaskController.canReplace()) {
                Boolean rejected=false;
                try { ContactIdMaskController.replaceNumber(c.Id,'DENIED'); }
                catch (AuraHandledException expected) { rejected=true; }
                System.assert(rejected);
                System.assertEquals('TEST-OLD',stored(c.Id));
            }
        }
        System.runAs(new User(Id=UserInfo.getUserId())) {
            PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name='Replace_Contact_ID' LIMIT 1];
            insert new PermissionSetAssignment(AssigneeId=worker.Id,PermissionSetId=ps.Id);
        }
        System.runAs(worker) {
            Account h = household();
            Contact c = makeMember(h.Id);
            System.assert(ContactIdMaskController.present(c.Id));
            ContactIdMaskController.replaceNumber(c.Id,' TEST-NEW ');
            System.assertEquals('TEST-NEW',stored(c.Id));
            c.Id_Number__c='TEST-APP';
            Account result = FoodBankService.saveHouseholdMembers(h.Id,new List<Contact>{c});
            System.assertEquals('TEST-APP',stored(c.Id));
            System.assertEquals('****',result.Contacts[0].Id_Number__c);
            System.assert(!JSON.serialize(result).contains('TEST-APP'));
        }
    }
}
