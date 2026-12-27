'use strict';
/*global _*/
/*global moment*/

Object.defineProperties(Date, {
  MIN_VALUE: {
    value: -8640000000000000 // A number, not a date
  },
  MAX_VALUE: {
    value: 8640000000000000
  },
  MIN_BIRTHDATE: {
    value: new Date("1/1/1800").getTime()
  }
});

/* Controllers for client view page */

angular.module('clientController', [
  'ngRoute',
  'angularjs-dropdown-multiselect'
]);

angular.module('clientController')
  .controller('clientController', ['sizeUsage', '$scope', '$location', '$timeout', '$window', '$routeParams', '$alert', '$q',
    'foundSettings', 'foundHousehold', 'fbHouseholdDetail', 'fbSaveHousehold', 'fbSaveHouseholdMembers',
    'fbSaveHouseholdAndMembers', 'fbCheckIn', 'fbVisitHistory', 'fbUpcomingAppointments', 'fbConfirmHouseholdReview',
  function(sizeUsage, $scope, $location, $timeout, $window, $routeParams, $alert, $q, foundSettings, foundHousehold,
    fbHouseholdDetail, fbSaveHousehold, fbSaveHouseholdMembers, fbSaveHouseholdAndMembers, fbCheckIn, fbVisitHistory, fbUpcomingAppointments, fbConfirmHouseholdReview) {

    $scope.sizesValid = sizeUsage.valid;
    $scope.contactid = $routeParams.clientContactId;
    // Show the annual-review reminder once when this household is opened for check-in.
    $scope.review = { visible: false, editing: false, saving: false, verified: [false, false, false, false] };
    function isReviewDue(dateValue) {
      if (!dateValue) return true;
      var d = new Date(String(dateValue).substring(0, 10) + 'T12:00:00');
      if (isNaN(d.getTime())) return true;
      d.setFullYear(d.getFullYear() + 1);
      return d <= new Date();
    }
    $scope.openReview = function() {
      var h = $scope.data.household;
      $scope.review.details = {
        address: h.address || '', city: h.city || '', state: h.state || '',
        postalCode: h.postalCode || '', phone: h.phone || '',
        proofOfAddress: h.proofOfAddress || '', reviewNotes: h.reviewNotes || '',
        members: (h.members || []).map(function(m) { return {
          id: m.id, firstName: m.firstName || '', lastName: m.lastName || '',
          inactive: m.inactive === 'Inactive'
        }; })
      };
      $scope.review.verified = [false, false, false, false];
      $scope.review.reviewer = '';
      $scope.review.editing = false;
      $scope.review.visible = true;
    };
    $scope.reviewContinue = function() { $scope.review.visible = false; $scope.review.editing = false; };
    $scope.addReviewMember = function() {
      $scope.review.details.members.push({firstName: '', lastName: '', inactive: false});
    };
    $scope.confirmReview = function() {
      if ($scope.review.saving || !$scope.review.reviewer || !$scope.review.verified.every(Boolean)) return;
      $scope.review.saving = true;
      var payload = angular.copy($scope.review.details);
      payload.verified = $scope.review.verified;
      fbConfirmHouseholdReview($scope.data.household.id, $scope.review.reviewer, payload).then(function(h) {
        $scope.data.household = h;
        $scope.review.saving = false;
        $scope.review.visible = false;
        $alert({title: 'Household review confirmed.', type: 'success', duration: 3});
      }, function(error) {
        $scope.review.saving = false;
        $alert({title: 'Review not saved.', content: error.message, type: 'danger'});
      });
    };



    $scope.settings = foundSettings;

    $scope.data = {};
    $scope.data.household = foundHousehold;
    // Annual review is a non-blocking inline reminder; do not open the review modal.

    $scope.upcomingAppointments = [];
    $scope.appointmentsLoading = true;
    $scope.appointmentsError = false;
    fbUpcomingAppointments($scope.contactid).then(function(appointments) {
      $scope.upcomingAppointments = appointments || [];
      $scope.appointmentsLoading = false;
    }, function() {
      $scope.appointmentsLoading = false;
      $scope.appointmentsError = true;
    });

    $scope.status = {};
    $scope.data.commodities = foundSettings.commodities;

    if ($scope.settings.general.trackPoints) {
      $scope.data.ptsRemaining = foundHousehold.currentPointsRemaining;
      $scope.data.ptsMonthly = foundHousehold.monthlyPointsAvailable;
      $scope.data.ratio =  Math.floor(foundHousehold.currentPointsRemaining * 100 / foundHousehold.monthlyPointsAvailable);
    }
    
    $scope.data.visitNotes = '';
    $scope.data.visitType = 'Select Option';
    $scope.data.visitDate = new Date();   

    $scope.data.boxType = foundHousehold.defaultBox;
    if (foundHousehold.commodityAvailability && foundHousehold.commodityAvailability.length > 0) {
      $scope.data.commodities = foundHousehold.commodityAvailability;      
    }
    $scope.data.visits = [];
    $scope.status.queriedVisits = false;

    $scope.data.memberList = [];
    _.forEach(foundHousehold.members, function(v) {
      $scope.data.memberList.push({
        memberData: _.clone(v)
      });
    });

    $scope.status.hasInfant = function() {
      var members = _.map($scope.data.memberList, ($scope.status.editingMembers ? 'memberDataEditable' : 'memberData'));
      return _.some(members, {ageGroup:'Infant'});
    };

    $scope.status.proofOfInfantNeeded = function() {
      var members = _.map($scope.data.memberList, ($scope.status.editingMembers ? 'memberDataEditable' : 'memberData'));
      var infants = _.filter(members, {ageGroup:'Infant'});
      return ($scope.settings.general.proofOfInfantRequired &&
                !(_.isEmpty(infants)) && !(_.every(infants, 'proofOfInfant')));
    };

    //determine if this client has exceeded the food bank visit frequency limit and set warning message appropriately
    $scope.visitorWarningMsg = function() {
      if (!$scope.data.household.mostRecentVisitDate) {
        return;
      } else if (typeof foundSettings.general.visitFrequencyLimit == 'undefined') {
        return;
      }else if (foundSettings.general.visitFrequencyLimit.toUpperCase() === 'WEEKLY') {
        //we assume weekly means a visit once per calendar week, with the week starting on Sunday
        //first determine the day of th week of today
        if (moment().week() === moment($scope.data.household.mostRecentVisitDate).week() &&
            (moment().diff($scope.data.household.mostRecentVisitDate,'days') <= 7)) {
          return 'Heads up! This client has already visited in the past calendar week.';
        } else {
          return;
        }
      } else if (foundSettings.general.visitFrequencyLimit.toUpperCase() === 'BIWEEKLY') {
        if ( ((moment().week() === moment($scope.data.household.mostRecentVisitDate).week()) ||
          (moment().subtract(1,'weeks').week() === moment($scope.data.household.mostRecentVisitDate).week())) &&
            (moment().diff($scope.data.household.mostRecentVisitDate,'days') <= 14)) {
          return 'Heads up! This client has already visited in the past two calendar weeks.';
        } else {
          return;
        }
      } else if (foundSettings.general.visitFrequencyLimit.toUpperCase() === 'MONTHLY') {
        if (moment().month() === moment($scope.data.household.mostRecentVisitDate).month() &&
            (moment().diff($scope.data.household.mostRecentVisitDate,'days') <= 31)) {
          return 'Heads up! This client has already visited in the past calendar month.';
        } else {
          return;
        }
      } else if (foundSettings.general.visitFrequencyLimit && foundSettings.general.visitFrequencyLimit.toUpperCase().match(/^EVERY\s+.*$/)) {
        var noOfDays = parseInt(/\d+/.exec(foundSettings.general.visitFrequencyLimit));
        if (moment().diff($scope.data.household.mostRecentVisitDate,'days') < noOfDays) {
          return 'Heads up! This client has already visited in the past ' + noOfDays + ' days.';
        } else {
          return;
        }
      } else {
        return;
      }
    };

    $scope.somethingIsBeingEdited = function() {
      return ($scope.status.editingAddress && $scope.status.editingNotes && $scope.status.editingTags && $scope.status.editingMembers);
    };

    $scope.saveAll = function() {
      var soon = $q.defer();
      $scope.data.allData = {};
      if ($scope.status.editingAddress) {
        _.assign($scope.data.allData, $scope.data.addressData);
        $scope.status.savingAddress = true;
      }
      if ($scope.status.editingTags) {
        _.assign($scope.data.allData, $scope.data.tagsData);
        $scope.status.savingTags = true;
      }
      if ($scope.status.editingNotes) {
        _.assign($scope.data.allData, $scope.data.notesData);
        $scope.status.savingNotes = true;
      }
      if ($scope.status.editingMembers) {
        $scope.status.savingMembers = true;

        if (_.isEqual($scope.data.allData, {})) {
          fbSaveHouseholdMembers($scope.data.household.id, _.map($scope.data.memberList, 'memberDataEditable')).then(
            function(result){
              $scope.data.household = result;
              $scope.data.memberList = [];
              _.forEach(result.members, function(v) {
                $scope.data.memberList.push({
                  memberData: _.clone(v)
                });
              });
              $scope.status.savingMembers = false;
              $scope.status.editingMembers = false;
              soon.resolve();
            },
            function(reason){
              $scope.status.savingClient = false;
              $alert({
                title: 'Failed to save changes.',
                content: reason.message,
                type: 'danger'
              });
              soon.reject();
            }
          );
        } else {
          fbSaveHouseholdAndMembers($scope.data.allData, _.map($scope.data.memberList, 'memberDataEditable')).then(
            function(result){
              $scope.data.household = result;
              $scope.data.memberList = [];
              _.forEach(foundHousehold.members, function(v) {
                $scope.data.memberList.push({
                  memberData: _.clone(v)
                });
              });
              $scope.status.savingMembers = false;
              $scope.status.editingMembers = false;
              soon.resolve();
            },
            function(reason){
              $scope.status.savingClient = false;
              $alert({
                title: 'Failed to save changes.',
                content: reason.message,
                type: 'danger'
              });
              soon.reject();
            }
          );
        }
      } else if (!_.isEqual($scope.data.allData, {})) {
        fbSaveHousehold($scope.data.allData, $scope.settings).then(
          function(result) {
            $scope.data.household = result;
            $scope.status.savingAddress = false;
            $scope.status.editingAddress = false;
            $scope.status.savingTags = false;
            $scope.status.editingTags = false;
            $scope.status.savingNotes = false;
            $scope.status.editingNotes = false;
            soon.resolve();
          },
          function(reason) {
            $scope.status.savingAddress = false;
            $scope.status.savingTags = false;
            $scope.status.savingNotes = false;
            $alert({
              title: 'Failed to save changes.',
              content: reason.message,
              type: 'danger'
            });
            soon.reject();
          }
        );
      } else {
        soon.resolve();
      }
      return soon.promise;
    };

    $scope.checkIn = function() {

      if ($scope.data.visitType == 'Select Option') {
        $scope.data.visitType = 'Food Bank';
      }

      if (!sizeUsage.valid($scope.data.commodities)) return;
      var comms = sizeUsage.collect($scope.data.commodities);

      $scope.saveAll().then(function() {

        var dd = String($scope.data.visitDate.getDate()).padStart(2, '0');
        var mm = String($scope.data.visitDate.getMonth() + 1).padStart(2, '0'); //January is 0!
        var yyyy = $scope.data.visitDate.getFullYear();
        var visitDate = mm + '/' + dd + '/' + yyyy;

        fbCheckIn($scope.data.household.id, $scope.contactid, comms, $scope.data.visitNotes, $scope.data.visitType, visitDate, $scope.data.household.householdComposition);
        $window.scrollTo(0,0);
        $alert({
          title: 'Checked in!',
          type: 'success',
          duration: 2
        });
        $timeout(function(){
          $location.url('/');
        }, 2000);
      });
    };

    $scope.recordVisit = function() {
      if (!sizeUsage.valid($scope.data.commodities)) return;
      $scope.saveAll().then(function() {
        sizeUsage.remember($scope.data.household.id, $scope.data.commodities);
        $location.url('/log_visit/' + $scope.data.household.id + '/' + $scope.contactid);
      });
    };

    $scope.addMember = function() {
      $scope.data.memberList.push({
        memberData: {},
        memberDataEditable: {}
      });
    };

    $scope.cancelEdit = function() {
      $location.url('/');  // might want to go somewhere based on routing param
    };
    
    $scope.fullView = function () {
      $window.open('/one/one.app#/sObject/' + $scope.data.household.id, '_blank');
    };

    $scope.scheduleAppointment = function () {
      $window.open('/apex/C501_Appointment_Schedule?id=' + $scope.contactid, '_blank');
    };

    $scope.modifyAppointments = function () {
      $window.open('/apex/C501_Appointment_Schedule?id=' + $scope.contactid + '&mode=modify', '_blank');
    };
    
    $scope.queryVisits = function() {
      if (!$scope.status.queriedVisits) {
        fbVisitHistory($scope.data.household.id).then(
          function(result) {
            $scope.data.visits = result;
            $scope.status.queriedVisits = true;
          },
          function(reason) {
            $alert({
              title: 'Failed to retrieve visit history.',
              content: reason.message,
              type: 'danger'
            });
            $scope.status.queriedVisits = true;
          }
        );
      }
    };

  }]);

angular.module('clientController')
  .controller('addressController', ['$scope', '$alert', 'fbSaveHousehold',
  function($scope, $alert, fbSaveHousehold) {

    $scope.status.editingAddress = false;
    $scope.status.savingAddress = false;

    $scope.status.proofOfAddressNeeded = function() {
      return ($scope.settings.general.proofOfAddressRequired &&
                ((!$scope.data.addressData && !$scope.data.household.proofOfAddress) ||
                 ($scope.data.addressData && !$scope.data.addressData.proofOfAddress)));
    };

    // Use the existing org setting for the household review interval (months).
    // A missing review date is overdue. Dates may arrive as ISO strings or epoch milliseconds.
    $scope.status.householdReviewDue = function() {
      var interval = Number($scope.settings.general.proofOfAddressUpdateInterval);
      if (!isFinite(interval) || interval <= 0) interval = 12;
      var value = $scope.data.household.lastReviewedDate;
      if (!value) return true;
      var reviewed = new Date(value);
      if (isNaN(reviewed.getTime())) return true;
      var due = new Date(reviewed.getTime());
      due.setMonth(due.getMonth() + interval);
      return due <= new Date();
    };

    $scope.editAddress = function() {
      $scope.data.addressData = {
        id: $scope.data.household.id,
        address: $scope.data.household.address,
        city: $scope.data.household.city,
        state: $scope.data.household.state,
        postalCode: $scope.data.household.postalCode,
        phone: $scope.data.household.phone,
        homeless: $scope.data.household.homeless,
        householdComposition: $scope.data.household.householdComposition,
        outofarea: $scope.data.household.outofarea,
        proofOfAddress: $scope.data.household.proofOfAddress
      };
      $scope.status.editingAddress = true;
    };

    $scope.saveAddress = function() {
      $scope.status.savingAddress = true;
      fbSaveHousehold($scope.data.addressData, $scope.settings).then(
        function(result) {
          $scope.data.household = result;
          $scope.status.savingAddress = false;
          $scope.status.editingAddress = false;
        },
        function(reason) {
          $scope.status.savingAddress = false;
          $alert({
            title: 'Failed to save changes.',
            content: reason.message,
            type: 'danger'
          });
        }
      );
    };

    $scope.cancelAddress = function() {
      $scope.status.editingAddress = false;
    };

  }]);

angular.module('clientController')
  .controller('notesController', ['$scope', 'fbSaveHousehold', '$alert',
  function($scope, fbSaveHousehold, $alert) {

    $scope.status.editingNotes = false;
    $scope.status.savingNotes = false;

    $scope.editNotes = function() {
      $scope.data.notesData = {
        id: $scope.data.household.id,
        notes: $scope.data.household.notes
      };
      $scope.status.editingNotes = true;
    };

    $scope.saveNotes = function() {
      $scope.status.savingNotes = true;
      fbSaveHousehold($scope.data.notesData).then(
        function(result){
          $scope.data.household = result;
          $scope.status.savingNotes = false;
          $scope.status.editingNotes = false;
        },
        function(reason){
          $scope.status.savingNotes = false;
          $alert({
            title: 'Failed to save changes.',
            content: reason.message,
            type: 'danger'
          });
        }
      );
    };

    $scope.cancelNotes = function() {
      $scope.status.editingNotes = false;
    };
  }]);

angular.module('clientController')
  .controller('tagsController', ['$scope', 'fbSaveHousehold', '$alert',
  function($scope, fbSaveHousehold, $alert) {

    $scope.status.editingTags = false;
    $scope.status.savingTags = false;

    $scope.data.tagsData = {
      id: $scope.data.household.id,
      tags: $scope.data.household.tags
    };

    $scope.updateTags = function() {
      $scope.data.tagsData.tags = _.intersection(
        $scope.tagDropdown.allTags, _.pluck($scope.tagDropdown.selected, 'id') );
    };

    $scope.tagDropdown = {
      allTags: _.union($scope.settings.tags, $scope.data.household.tags),
      options: _.map(_.union($scope.settings.tags, $scope.data.household.tags),
                        function(v) { return {id: v, label: v}; }),
      selected: _.map($scope.data.household.tags, function(v) { return {id: v, label: v}; }),
      events: {
        onItemSelect: $scope.updateTags,
        onItemDeselect: $scope.updateTags
      },
      settings: {
        showCheckAll: false,
        showUncheckAll: false,
        dynamicTitle: false
      }
    };

    $scope.editTags = function() {
      $scope.status.editingTags = true;
    };

    $scope.saveTags = function() {
      $scope.status.savingTags = true;
      fbSaveHousehold($scope.data.tagsData).then(
        function(result){
          $scope.data.household = result;
          $scope.status.savingTags = false;
          $scope.status.editingTags = false;
        },
        function(reason){
          $scope.status.savingTags = false;
          $alert({
            title: 'Failed to save changes.',
            content: reason.message,
            type: 'danger'
          });
        }
      );
    };

    $scope.cancelTags = function() {
      $scope.data.tagsData.tags = $scope.data.household.tags;
      $scope.tagDropdown.selected = _.map($scope.data.household.tags, function(v) { return {id: v, label: v}; });
      $scope.status.editingTags = false;
    };
  }]);

angular.module('clientController')
  .controller('memberListController', ['$scope', '$alert', '$modal', 'basePath', 'fbSaveHouseholdMembers',
  function($scope, $alert, $modal, basePath, fbSaveHouseholdMembers) {

    $scope.status.editingMembers = false;
    $scope.status.savingMembers = false;

    $scope.checkBirthdate = function (date) {
      
        try {
          if (date.getTime() <= Date.MIN_BIRTHDATE) {
            return null;
          }
        }
        catch(err) {
          return null;
        }

        return date;
    };

    $scope.editMembers = function() {
      _.forEach($scope.data.memberList, function(v) {
        v.memberDataEditable = _.clone(v.memberData);
        v.memberDataEditable.newIdNumber = '';
      });
      $scope.status.editingMembers = true;
    };

    $scope.deleteMember = function(i) {
      if ($scope.data.memberList[i].memberDataEditable.id) {
        $scope.data.memberList.splice(i, 1);
      }
    };

    $scope.saveMembers = function() {
      $scope.status.savingMembers = true;
      fbSaveHouseholdMembers($scope.data.household.id, _.map($scope.data.memberList, 'memberDataEditable')).then(
        function(result){
          $scope.data.household = result;
          $scope.data.memberList = [];
          _.forEach(result.members, function(v) {
            $scope.data.memberList.push({
              memberData: _.clone(v)
            });
          });
          $scope.status.savingMembers = false;
          $scope.status.editingMembers = false;
        },
        function(reason){
          $scope.status.savingMembers = false;
          $alert({
            title: 'Failed to save changes.',
            content: reason.message,
            type: 'danger'
          });
        }
      );
    };

    $scope.cancelMembers = function() {
      _.forEach($scope.data.memberList, function(v) {
        if (v.memberDataEditable) v.memberDataEditable.newIdNumber = '';
      });
      $scope.status.editingMembers = false;
    };
  }]);
