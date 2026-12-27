public with sharing class FoodBankService {

    private static String Unknown = 'Unknown';
    // Trigger NPSP Logic to update name based on NPSP Settings
    private static String NPSPTriggerNameUpdate = 'REPLACE';

    public class FoodBankException extends Exception {}

    private map<String, String> params = ApexPages.CurrentPage().getParameters();

    public Class ClientCheckin {
        public Id clientId { get; private set; }
        public Id clientContactId { get; private set; }
        public String name { get; private set; }
        public Decimal pointsRemaining { get; private set; }
        public String boxSize { get; private set; }
        public DateTime checkInTime { get; private set; }
        public Boolean checkinNotToday { get; private set; }
        public String commodityUsageJson { get; private set; }
    }

    @RemoteAction
    public static List<FoodBankIntakeApprovals.IntakeGroup> getPendingIntakes() {
        return FoodBankIntakeApprovals.pending();
    }

    @RemoteAction
    public static String decideIntake(Id primaryId, String decision) {
        return FoodBankIntakeApprovals.decide(primaryId, decision);
    }

    @RemoteAction
    public static List<FoodBankIntakeApprovals.DuplicateHousehold> findIntakeDuplicates(Id primaryId) {
        return FoodBankIntakeApprovals.findDuplicates(primaryId);
    }

    @RemoteAction
    public static String mergeIntakeHousehold(Id primaryId, Id accountId) {
        return FoodBankIntakeApprovals.mergeIntoHousehold(primaryId, accountId);
    }

    @RemoteAction
    public static String mergeIntakeWithMatches(Id primaryId, Id accountId, String matchesJson) {
        Map<Id, Id> matches = (Map<Id, Id>)JSON.deserialize(matchesJson, Map<Id, Id>.class);
        if (matches == null) throw new FoodBankException('Reload the intake before merging.');
        return FoodBankIntakeApprovals.mergeIntoHousehold(primaryId, accountId, matches);
    }

    @RemoteAction
    public static list<ClientCheckin> getCheckedInList() {
        list<ClientCheckin> chkList = new list<ClientCheckin>();

        //for (Food_Bank_Checkin__c fbc : Food_Bank_Checkin__c.getAll().values()) {
        //    delete fbc;
        //}

        // Get all the Visitor Names
        List<Id> contactIds = new List<Id>();
        for (Food_Bank_Checkin__c fbc : Food_Bank_Checkin__c.getAll().values()) {
            contactIds.add(fbc.Visitor__c);
        }

        Map<String, String> contactNames = FoodBankService.getContactNames(contactIds);

        for (Food_Bank_Checkin__c fbc : Food_Bank_Checkin__c.getAll().values()) {

            ClientCheckin cc = new ClientCheckin();
            cc.clientId = fbc.name;
            if (contactNames.containsKey(fbc.Visitor__c)) {
                cc.name = String.format('{0} Household', new String[]{contactNames.get(fbc.Visitor__c)});
            } else {
                cc.name = 'Unknown Household';
            }
            cc.clientContactId = fbc.Visitor__c;
            cc.pointsRemaining = fbc.Points_Remaining__c;
            cc.boxSize = fbc.Box_Size__c;
            cc.checkInTime = fbc.Check_In_Time__c;
            cc.checkinNotToday = (cc.checkInTime != null && cc.checkInTime.date() != Date.today());
            cc.commodityUsageJson = fbc.Commodity_Usage_JSON__c;
            chkList.add( cc );
        }

        // Sort List
        for (Integer i = 0; i < chkList.size(); i++) {

            for (Integer j = i; j > 0; j--) {

                if (chkList[j-1].checkInTime < chkList[j].checkInTime){
                    ClientCheckin temp = chkList[j];
                    chkList[j] = chkList[j-1];
                    chkList[j-1] = temp;
                }
            }
        }

        return chkList;
    }

    // Upcoming household appointments displayed alongside the check-in form.
    public class UpcomingAppointment {
        public Id scheduledId { get; set; }
        public String scheduledName { get; set; }
        public Id appointmentId { get; set; }
        public String appointmentName { get; set; }
        public Date appointmentDate { get; set; }
        public String appointmentTime { get; set; }
    }

    @RemoteAction
    public static List<UpcomingAppointment> getUpcomingHouseholdAppointments(Id contactId) {
        List<UpcomingAppointment> result = new List<UpcomingAppointment>();
        if (contactId == null) return result;
        List<Contact> contacts = [SELECT AccountId FROM Contact WHERE Id = :contactId LIMIT 1];
        if (contacts.isEmpty() || contacts[0].AccountId == null) return result;
        Id householdId = contacts[0].AccountId;
        for (C501_Appointment_Scheduled__c scheduled : [
            SELECT Id, Name, C501_Appointment__c, C501_Appointment__r.Name,
                   Date__c, Time__c
            FROM C501_Appointment_Scheduled__c
            WHERE Account__c = :householdId
              AND Canceled__c = false
              AND Date__c >= :Date.today()
            ORDER BY Date__c ASC, Time__c ASC
            LIMIT 500
        ]) {
            UpcomingAppointment item = new UpcomingAppointment();
            item.scheduledId = scheduled.Id;
            item.scheduledName = scheduled.Name;
            item.appointmentId = scheduled.C501_Appointment__c;
            item.appointmentName = scheduled.C501_Appointment__r == null ? null : scheduled.C501_Appointment__r.Name;
            item.appointmentDate = scheduled.Date__c;
            item.appointmentTime = scheduled.Time__c;
            result.add(item);
        }
        return result;
    }

    @RemoteAction
    public static Account getHouseholdDetail( Id hhid ) {
        Account hh =
            [select Id, Name, CreatedDate, LastModifiedDate, First_Visit__c, Most_Recent_Visit__c,
                Total_Visits__c, Homeless__c, Household_Composition__c, Out_Of_Area__c, BillingStreet, BillingCity, BillingState, BillingPostalCode,
                Inactive__c, Notes__c, Source__c, External_ID__c, Adults__c,
                Children__c, Infants__c, Seniors__c, Tags__c,
                Staff_Notes__c, Phone, Proof_of_Address__c, Proof_of_Address_Date__c,
                Last_Reviewed_Date__c, Last_Reviewed_By__c, Review_Notes__c,
                (select Id, Name, FirstName, LastName, Age_Group__c, Age__c, Birthdate, Proof_of_Infant__c, Inactive__c, Gender__c, Id_Number__c
                    from Contacts order by Inactive__c ASC, Age__c DESC),
                (select Visit_Date__c, Points_Used__c, Commodity_Usage_JSON__c from FoodBankVisits__r where Visit_Date__c = THIS_QUARTER)
                from Account where id = :hhid];

        if (FoodBankSettings.general.Track_Points__c)
            hh.Monthly_Points_Available__c = getMonthlyPoints( hh );

        // Get any Checkin Commodities Pending
        Food_Bank_Checkin__c fbc = Food_Bank_Checkin__c.getInstance( hhid );
        if (fbc != null) {
            hh.Pending_Commodity_Usage_JSON__c = fbc.Commodity_Usage_JSON__c; 
            hh.Pending_Notes__c = fbc.Notes__c; 
        }

        /*
        // if last visit date is not this month, recalculate points
        if (FoodBankSettings.general.Track_Points__c) {
            hh.Monthly_Points_Available__c = getMonthlyPoints( hh );
            if (hh.Most_Recent_Visit__c == null) {
                hh.Current_Points_Used__c = 0;
            } else if (hh.Current_Points_Used__c == null || hh.Most_Recent_Visit__c.year() != system.today().year() || hh.Most_Recent_Visit__c.month() != system.today().month()) {
                AggregateResult ar = [SELECT SUM(Points_Used__c) TotalPoints FROM Food_Bank_Visit__c WHERE Id = : hh.id AND Visit_Date__c = THIS_MONTH];
                Decimal pu = (Decimal)(ar.get('TotalPoints'));
                hh.Current_Points_Used__c = (pu == null) ? 0 : pu;
            }
        }
        */
        // Sanitize the actual remoting response, including responses after saves.
        for (Contact member : hh.Contacts) {
            member.Id_Number__c = String.isBlank(member.Id_Number__c) ? null : '****';
        }
        return hh;
    }

    @RemoteAction
    public static list<Food_Bank_Visit__c> getVisitHistory( Id hhid ) {
        return
            [select Id, Visit_Date__c, Box_Type__c, Points_Used__c, Checkout_Weight__c, Notes__c, Visitor__r.Name, Visit_Type__c
                from Food_Bank_Visit__c
                where Household__c = :hhid and Visitor_Related__c = false
                order by Visit_Date__c DESC limit 20];
    }

    // Annual review: persist corrections and audit in one transaction. No household member is deleted.
    @RemoteAction
    public static Account confirmHouseholdReview(Id householdId, String reviewer, String payloadJson) {
        if (householdId == null || String.isBlank(reviewer) || reviewer.trim().length() > 80)
            throw new FoodBankException('Enter the staff name or initials (80 characters maximum).');
        if (String.isBlank(payloadJson))
            throw new FoodBankException('Review details are required.');
        Map<String, Object> data = (Map<String, Object>) JSON.deserializeUntyped(payloadJson);
        List<Object> checks = (List<Object>) data.get('verified');
        if (checks == null || checks.size() != 4)
            throw new FoodBankException('All four review sections must be verified.');
        for (Object checked : checks) {
            if ((Boolean) checked != true) throw new FoodBankException('All four review sections must be verified.');
        }
        Account hh = [SELECT Id FROM Account WHERE Id = :householdId LIMIT 1 FOR UPDATE];
        hh.BillingStreet = (String) data.get('address');
        hh.BillingCity = (String) data.get('city');
        hh.BillingState = (String) data.get('state');
        hh.BillingPostalCode = (String) data.get('postalCode');
        hh.Phone = (String) data.get('phone');
        hh.Proof_of_Address__c = (String) data.get('proofOfAddress');
        // Confirming the address re-verifies proof even when its value is unchanged.
        // The Account before-trigger clears this date when proof is blank.
        hh.Proof_of_Address_Date__c = String.isBlank(hh.Proof_of_Address__c) ? null : Date.today();
        hh.Review_Notes__c = (String) data.get('reviewNotes');
        hh.Last_Reviewed_By__c = reviewer.trim();
        hh.Last_Reviewed_Date__c = Date.today();
        List<Object> members = (List<Object>) data.get('members');
        if (members == null) throw new FoodBankException('Household members must be verified.');
        Set<Id> existingIds = new Set<Id>();
        for (Contact c : [SELECT Id FROM Contact WHERE AccountId = :householdId]) existingIds.add(c.Id);
        List<Contact> changes = new List<Contact>();
        for (Object entry : members) {
            Map<String, Object> m = (Map<String, Object>) entry;
            String lastName = (String) m.get('lastName');
            if (String.isBlank(lastName)) throw new FoodBankException('Each member needs a last name.');
            Contact c = new Contact(AccountId = householdId, FirstName = (String) m.get('firstName'), LastName = lastName);
            if (m.get('id') != null && String.valueOf(m.get('id')) != '') {
                Id memberId = (Id) String.valueOf(m.get('id'));
                if (!existingIds.contains(memberId)) throw new FoodBankException('Household member does not belong to this household.');
                c.Id = memberId;
            }
            c.Inactive__c = m.get('inactive') == true;
            changes.add(c);
        }
        update hh;
        if (!changes.isEmpty()) upsert changes;
        return getHouseholdDetail(householdId);
    }

    @RemoteAction
    public static Account saveHousehold( Account hh ) {

        hh.Name = FoodBankService.NPSPTriggerNameUpdate;

        if (hh.Id == null)
            insert hh;
        else
            update hh;

        hh = getHouseholdDetail( hh.Id );
        return hh;
    }

    @RemoteAction
    public static Account saveHouseholdAndMembers( Account hh, list<Contact> clients) {

        hh.Name = FoodBankService.NPSPTriggerNameUpdate;

        hh.Monthly_Points_Available__c = getMonthlyPoints( hh );  // is this by trigger?  how about the name?
        if (hh.Id == null)
            insert hh;
        else
            update hh;

        return saveHouseholdMembers( hh.id, clients );
    }

    @RemoteAction
    public static Account saveHouseholdMembers( Id hhId, list<Contact> clients ) {

        if (clients != null) {
            list<Contact> clientsToInsert = new list<Contact>();
            list<Contact> clientsToUpdate = new list<Contact>();
            set<Id> clientIds = new set<Id>();

            Account addressSource = getHouseholdDetail(hhId);
            Set<Id> replacements = new Set<Id>();
            Boolean creatingWithId = false;
            for (Contact incoming : clients) {
                if (incoming.LastName == null) continue;
                // Sparse DML: omitted, null and masked fields must not clear existing IDs.
                Contact client = new Contact(Id = incoming.Id);
                for (String fieldName : new List<String>{'FirstName','LastName','Age_Group__c',
                        'Gender__c','Age__c','Inactive__c','Birthdate','Proof_of_Infant__c'}) {
                    if (incoming.isSet(fieldName)) client.put(fieldName, incoming.get(fieldName));
                }
                String candidate = incoming.Id_Number__c;
                if (!String.isBlank(candidate) && candidate.trim() != '****') {
                    client.Id_Number__c = ContactIdMaskController.validateReplacement(candidate);
                    if (client.Id == null) creatingWithId = true;
                    else replacements.add(client.Id);
                }
                if (client.LastName != null) {

                    client.AccountId = hhId;

                    // ToDo - Integrate with NPSP Address Management 
                    Account hh = addressSource;
                    client.MailingStreet = hh.BillingStreet;
                    client.MailingCity = hh.BillingCity;
                    client.MailingState = hh.BillingState;
                    client.MailingPostalCode = hh.BillingPostalCode;

                    if (client.Id == null) {
                        clientsToInsert.add(client.clone());
                    } else {
                        clientsToUpdate.add(client);
                        clientIds.add(client.Id);
                    }
                }
            }
            
            if (creatingWithId || !replacements.isEmpty()) {
                ContactIdMaskController.checkMembers(hhId, replacements, creatingWithId);
            }
            list<Contact> clientsToDelete = [select id from Contact where AccountId = : hhId
                and Id not in :clientIds];

            if (!clientsToDelete.isEmpty())
                delete clientsToDelete;
            if (!clientsToUpdate.isEmpty())
                update clientsToUpdate;
            if (!clientsToInsert.isEmpty())
                insert clientsToInsert;
        }

        return getHouseholdDetail( hhId );
    }

    static Decimal getMonthlyPoints( Account hh ) {
        Decimal pts = 0;
        if (hh != null) {
            if (FoodBankSettings.general.Monthly_Base_Points__c != null)
                pts += FoodBankSettings.general.Monthly_Base_Points__c;
            if (FoodBankSettings.general.Monthly_points_per_Adult__c != null && hh.Adults__c != null)
                pts += (FoodBankSettings.general.Monthly_points_per_Adult__c * hh.Adults__c);
            if (FoodBankSettings.general.Monthly_points_per_Adult__c != null && hh.Seniors__c != null)
                pts += (FoodBankSettings.general.Monthly_points_per_Adult__c * hh.Seniors__c);
            if (FoodBankSettings.general.Monthly_points_per_Child__c != null && hh.Children__c != null)
                pts += (FoodBankSettings.general.Monthly_points_per_Child__c * hh.Children__c);
            if (FoodBankSettings.general.Monthly_points_per_Child__c != null && hh.Infants__c != null)
                pts += (FoodBankSettings.general.Monthly_points_per_Child__c * hh.Infants__c);
        }
        return pts;
    }

    static Map<String, String> getContactNames(List<Id> contactids){
        
        if (contactIds == null || contactids.isEmpty()) {
            return new Map<String, String>();
        }

		Map<String, String> contactNames = new Map<String, String>();
        for (Contact contactRecord :[select Id, AccountId, Name from Contact where id in :contactids]) {
            contactNames.put(contactRecord.Id, contactRecord.Name);
        }

        return contactNames;
    }

    static String getContactName(Id contactid){
        
        if (contactId == null) {
            return FoodBankService.Unknown;
        }

		//Contact c = [select id, name from Contact where id =: contactid];
        list<Contact> c = [select Id, AccountId, Name from Contact where id =: contactid];
        if (!c.isEmpty()) {
            return c[0].Name;
        }

        return FoodBankService.Unknown;
    }


    @RemoteAction
    public static Account createNewHousehold( Account hhData, list<Contact> clientData ) {
        Account hh;

        // calculate points and commodity data and save

        return hh;
    }

    private static final String DEFAULT_SIZES = 'Preemie,Newborn,1,2,3,4,5,6,7,8';
    private static String sizeOptions(Food_Bank_Commodity__c item) {
        if (String.isNotBlank(item.Size_Options__c)) return item.Size_Options__c;
        return (item.Name == 'Diaper' || item.Name == 'Diapers') ? DEFAULT_SIZES : null;
    }

    @TestVisible
    private static void validateSizes(Map<String,Integer> usage) {
        if (usage == null || usage.isEmpty()) return;
        Map<String, String> options = new Map<String, String>{
            'Diaper' => DEFAULT_SIZES,
            'Diapers' => DEFAULT_SIZES
        };
        for (Food_Bank_Commodity__c item : FoodBankSettings.commodities) {
            if (sizeOptions(item) != null) options.put(item.Name, sizeOptions(item));
        }
        for (String item : options.keySet()) {
            String prefix = item + ':';
            Set<String> allowed = new Set<String>();
            for (String label : options.get(item).split(',')) {
                if (String.isNotBlank(label)) allowed.add(prefix + label.trim());
            }
            Integer total = 0;
            for (String key : usage.keySet()) {
                if (!key.startsWith(prefix)) continue;
                if (!allowed.contains(key) || usage.get(key) == null || usage.get(key) <= 0)
                    throw new FoodBankException('Invalid size or quantity for ' + item);
                total += usage.get(key);
            }
            if (total != (usage.containsKey(item) ? usage.get(item) : 0))
                throw new FoodBankException(item + ' size quantities must match Used Today.');
        }
    }

    @RemoteAction
    public static void checkIn( Id hhid, Id contactid, Map<String, Integer> commodityUsage, String visitNotes, String visitType, String visitDate, String householdComposition) {

        validateSizes(commodityUsage);
        Food_Bank_Checkin__c fbc = new Food_Bank_Checkin__c();

        System.debug('*****FoodBankService::checkIn visittype: ' + visitType + ' visitDate: ' + visitDate);

        Account hh =
            [select id, Name, Adults__c, Seniors__c, Children__c, Infants__c,
                (select Points_Used__c from FoodBankVisits__r where Visit_Date__c = THIS_MONTH)
                from Account where id = :hhid];

        hh.Household_Composition__c = householdComposition;
        update hh;

        if (Food_Bank_Checkin__c.getInstance( hhid ) != null) {
            throw new FoodBankException('Already checked in.');
        } else {
            fbc.name = hhid;
            fbc.Points_Remaining__c = getMonthlyPoints( hh );
            for (Food_Bank_Visit__c cv : hh.FoodBankVisits__r)
                if (cv.Points_Used__c != null) fbc.Points_Remaining__c -= cv.Points_Used__c;

            Datetime currentDatetime = Datetime.now();
            Date currentDate = currentDatetime.date();
            Date visitDateIncoming = Date.parse(visitDate);
            Integer dayDifference = currentDate.daysBetween(visitDateIncoming);

            Datetime visitDatetime = currentDatetime.addDays(dayDifference);

            System.debug('*****FoodBankService::checkIn visitDatetime: ' + visitDatetime + 'dayDifference: ' + dayDifference);

            fbc.Check_In_Time__c = visitDatetime;
            fbc.Visitor__c = contactid;
            fbc.Notes__c = visitNotes;
            fbc.Visit_Type__c = visitType;

            if (commodityUsage != null && !commodityUsage.isEmpty()) {
                fbc.Commodity_Usage_JSON__c = JSON.serialize(commodityUsage);
                if (fbc.Commodity_Usage_JSON__c.length() > 255)
                    throw new FoodBankException('Commodity details exceed check-in storage. Shorten size labels.');
            }

            insert fbc;
        }
    }

    @RemoteAction
    public static void cancelCheckIn( Id hhid ) {
        Food_Bank_Checkin__c fbc = Food_Bank_Checkin__c.getInstance( hhid );
        if (fbc != null) delete fbc;
    }

    @RemoteAction
    public static FoodBankStats getStats( String timeframe ) {

        FoodBankStats s = new FoodBankStats();
        s.queryStats(timeframe);
        return s;
    }

    @RemoteAction
    public static String getCustomLabel( String label ) {

        if (label == 'Box_Type__c')
            return System.Label.Food_Bank_Box_Type;

        return 'Undefined';
    }

// TODO: REFACTOR FOR CONSISTENCY????
    public Class ClientHousehold {
        public String id;
        public String contactid;
        public String value;
        public String name;
        public String addr;
        //public list<String> tags;
    }

    // queryHouseholds
    //  
    // query: User entered string in UI (e.g., name, address, partial address)  
    @RemoteAction
    public static list<ClientHousehold> queryHouseholds( String query){//, Boolean includeInactive ) {
        list<ClientHousehold> hhRet = new list<ClientHousehold>();

        // Id Number search: back part of the Id can frequently change so stripe off back half of query to try for match
        String halfquery = query;
        if (halfquery.length() >= 16) {
            query.left(query.length() / 2);
        }

        // Expand to return all Clients for a household
        List<List<SObject>> resultList =
            [FIND :(query + '* OR ' + halfquery + '*') 
                RETURNING Contact( 
                    Name, Id_Number__c, MailingStreet,
                    Account.Name, Account.Id
                WHERE Account.Inactive__c != true
                ORDER BY Name)];

// TODO: should not need to translate here
        for (sObject obj : resultList[0]) {
            Contact rec = (Contact)obj;
            ClientHousehold chh = new ClientHousehold();
            chh.id = rec.Account.Id;
            chh.contactid = rec.Id;

            // name and addr are displayed in UI for selection
            chh.name = rec.Name;
            chh.addr = rec.MailingStreet;

            chh.value = 
                ((rec.Id_Number__c != null) ? ' (****)' : '')
                + ((rec.MailingStreet != null) ? (' (' + rec.MailingStreet + ')') : '');

            hhRet.add( chh );
        }

        return hhRet;
    }

    // custom class allows us to return all settings in a single remote call
    public class AppSettings {
        public Boolean canReplaceId { get; set; }
        public Food_Bank_Settings__c general { get; set; }
        public List<Food_Bank_Commodity__c> commodities { get; set; }
        public List<Food_Bank_Box_Settings__c> boxes { get; set; }
    }

    @RemoteAction
    public static AppSettings getAppSettings() {
        AppSettings s = new AppSettings();
        s.canReplaceId = ContactIdMaskController.canReplace();
        s.general = FoodBankSettings.general;
        s.commodities = FoodBankSettings.commodities;
        for (Food_Bank_Commodity__c item : s.commodities) item.Size_Options__c = sizeOptions(item);
        s.boxes = FoodBankSettings.boxes;
        return s;
    }

    @RemoteAction
    public static Id logVisit( Id hhId, Id contactId, String boxType, Decimal checkoutWeight, Integer pointsUsed, Map<String, Integer> commodityUsage, String visitNotes) {

        // get the HH detail
        Account[] hhs =
            [select Id, Name, Adults__c, Children__c, Infants__c, Seniors__c, Homeless__c, Out_Of_Area__c, Inactive__c
                from Account where id = :hhid];

        if ( hhs.isEmpty() ) {
            throw new FoodBankException('Household not found.');
        }

        Account hh = hhs[0];

        // TODO: validate remaining points? non-negative and under limit (unless setting allows exception)

        // TODO: activate inactive client? or disallow visit?

        // Validate Contact references are still valid because between the checkin time and log visit the Contact could have been deleted
        list<Contact> c = [select id from Contact where id = :contactid];
        if (c.isEmpty()) {
            contactid = null;
        }

        Food_Bank_Checkin__c fbc = Food_Bank_Checkin__c.getInstance( hhid );
        if (fbc != null && fbc.Visitor__c != null) {
            c = [select id from Contact where id = :fbc.Visitor__c];
            if (c.isEmpty()) {
                fbc.Visitor__c = null;
            }
        }

        System.debug('*****FoodBankService::logVisit Check_In_Time__c: ' + ((fbc != null && fbc.Check_In_Time__c != null) ? fbc.Check_In_Time__c : Datetime.now()));

        // log the visit
        Food_Bank_Visit__c cv = new Food_Bank_Visit__c(
            Household__c = hh.Id,
            Adults__c = hh.Adults__c,
            Seniors__c = hh.Seniors__c,
            Children__c = hh.Children__c,
            Infants__c = hh.Infants__c,
            Homeless__c = hh.Homeless__c,
            Out_Of_Area__c = hh.Out_Of_Area__c,
            Points_Used__c = pointsUsed,
            Checkout_Weight__c = checkoutWeight,
            Box_Type__c = boxType,
            Notes__c = visitNotes,
            Visit_Type__c = (fbc != null && fbc.Visit_Type__c != null) ? fbc.Visit_Type__c : 'Food Bank',
            Visit_Date__c = (fbc != null && fbc.Check_In_Time__c != null) ? fbc.Check_In_Time__c : Datetime.now(),
            Visitor__c = (fbc != null && fbc.Visitor__c != null) ? fbc.Visitor__c : contactid
        );
        // A normal single checkout sends the commodity map from Angular. Check Out All
        // intentionally sends an empty map, so read the selections from this household's
        // current check-in record. The JSON keys are commodity names and are not hardcoded;
        // every selected commodity with a positive quantity is copied to the visit.
        if ((commodityUsage == null || commodityUsage.isEmpty()) &&
            fbc != null && String.isNotBlank(fbc.Commodity_Usage_JSON__c)) {
            try {
                Map<String, Object> pendingUsage =
                    (Map<String, Object>)JSON.deserializeUntyped(fbc.Commodity_Usage_JSON__c);
                commodityUsage = new Map<String, Integer>();

                for (String commodityName : pendingUsage.keySet()) {
                    Object rawQuantity = pendingUsage.get(commodityName);
                    if (rawQuantity == null) continue;

                    Integer quantity = Decimal.valueOf(String.valueOf(rawQuantity)).intValue();
                    if (quantity > 0) commodityUsage.put(commodityName, quantity);
                }
            } catch (Exception commodityParseException) {
                throw new FoodBankException('Unable to read pending commodities. Review this check-in.');
            }
        }

        validateSizes(commodityUsage);
        if (commodityUsage != null && !commodityUsage.isEmpty())
            cv.Commodity_Usage_JSON__c = JSON.serializePretty(commodityUsage);

        try {
            insert cv;

            // TODO: recalc and save the remaining points on household
            if (pointsUsed != null && pointsUsed > 0) {}

            // remove the client from checkin list
            if (fbc != null) delete fbc;

        } catch (Exception ex) {
            system.debug(ex.getMessage());
        }

        return cv.id;
    }
}
