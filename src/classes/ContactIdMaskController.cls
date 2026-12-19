public with sharing class ContactIdMaskController {
    private static void requireAccess(Id contactId, Boolean writing) {
        if (contactId == null || contactId.getSObjectType() != Contact.SObjectType ||
            !Contact.SObjectType.getDescribe().isAccessible() ||
            (writing && (!Contact.SObjectType.getDescribe().isUpdateable() ||
             !FeatureManagement.checkPermission('Replace_Contact_ID')))) {
            throw new AuraHandledException('Access denied.');
        }
        Id actor = UserInfo.getUserId();
        List<UserRecordAccess> rights = [SELECT RecordId, HasReadAccess, HasEditAccess
            FROM UserRecordAccess WHERE UserId = :actor AND RecordId = :contactId];
        if (rights.isEmpty() || !rights[0].HasReadAccess || (writing && !rights[0].HasEditAccess)) {
            throw new AuraHandledException('Access denied.');
        }
    }
    @AuraEnabled
    public static Boolean present(Id contactId) {
        requireAccess(contactId, false);
        return [SELECT COUNT() FROM Contact WHERE Id = :contactId AND Id_Number__c != null] > 0;
    }
    @AuraEnabled
    public static void replaceNumber(Id contactId, String replacement) {
        if (String.isBlank(replacement)) return;
        String value = validateReplacement(replacement);
        requireAccess(contactId, true);
        // Narrow system-mode write to a field hidden by FLS. Never accept an sObject from the caller.
        try {
            update new Contact(Id = contactId, Id_Number__c = value);
        } catch (Exception e) {
            throw new AuraHandledException('Unable to save the replacement.');
        }
    }
    public static Boolean canReplace() {
        return FeatureManagement.checkPermission('Replace_Contact_ID');
    }
    public static String validateReplacement(String candidate) {
        String trimmed = candidate == null ? '' : candidate.trim();
        if (String.isBlank(trimmed) || trimmed.length() > 100 || trimmed.contains('*')) {
            throw new AuraHandledException('Invalid ID replacement.');
        }
        return trimmed;
    }
    public static void checkMembers(Id householdId, Set<Id> requested, Boolean creating) {
        if (householdId == null || !canReplace() || requested.size() > 200 ||
            (creating && !Contact.SObjectType.getDescribe().isCreateable()) ||
            (!requested.isEmpty() && !Contact.SObjectType.getDescribe().isUpdateable())) {
            throw new AuraHandledException('ID update denied.');
        }
        Id actor = UserInfo.getUserId();
        List<UserRecordAccess> house = [SELECT RecordId, HasEditAccess FROM UserRecordAccess
            WHERE UserId = :actor AND RecordId = :householdId];
        if (house.isEmpty() || !house[0].HasEditAccess) {
            throw new AuraHandledException('Household access denied.');
        }
        if (requested.isEmpty()) return;
        Integer matched = [SELECT COUNT() FROM Contact WHERE AccountId = :householdId AND Id IN :requested];
        if (matched != requested.size()) throw new AuraHandledException('Invalid household member.');
        Set<Id> editable = new Set<Id>();
        for (UserRecordAccess accessRow : [SELECT RecordId, HasEditAccess FROM UserRecordAccess
                WHERE UserId = :actor AND RecordId IN :requested]) {
            if (accessRow.HasEditAccess) editable.add(accessRow.RecordId);
        }
        if (!editable.containsAll(requested)) throw new AuraHandledException('Member access denied.');
    }
}
