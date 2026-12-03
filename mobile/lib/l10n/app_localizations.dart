import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_am.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('am'),
    Locale('en')
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Smart Home Ethiopia'**
  String get appTitle;

  /// No description provided for @login.
  ///
  /// In en, this message translates to:
  /// **'Login'**
  String get login;

  /// No description provided for @register.
  ///
  /// In en, this message translates to:
  /// **'Register'**
  String get register;

  /// No description provided for @email.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get email;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @fullName.
  ///
  /// In en, this message translates to:
  /// **'Full Name'**
  String get fullName;

  /// No description provided for @phone.
  ///
  /// In en, this message translates to:
  /// **'Phone'**
  String get phone;

  /// No description provided for @dashboard.
  ///
  /// In en, this message translates to:
  /// **'My Home'**
  String get dashboard;

  /// No description provided for @addDevice.
  ///
  /// In en, this message translates to:
  /// **'Add Device'**
  String get addDevice;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @logout.
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @energy.
  ///
  /// In en, this message translates to:
  /// **'Energy'**
  String get energy;

  /// No description provided for @currentPower.
  ///
  /// In en, this message translates to:
  /// **'Current Power'**
  String get currentPower;

  /// No description provided for @cost.
  ///
  /// In en, this message translates to:
  /// **'Cost'**
  String get cost;

  /// No description provided for @noDevices.
  ///
  /// In en, this message translates to:
  /// **'No devices yet'**
  String get noDevices;

  /// No description provided for @addFirstDevice.
  ///
  /// In en, this message translates to:
  /// **'Add your first SHE device to get started'**
  String get addFirstDevice;

  /// No description provided for @provisioning.
  ///
  /// In en, this message translates to:
  /// **'Add Device'**
  String get provisioning;

  /// No description provided for @scanQrCode.
  ///
  /// In en, this message translates to:
  /// **'Scan the QR code on your device'**
  String get scanQrCode;

  /// No description provided for @macAddress.
  ///
  /// In en, this message translates to:
  /// **'MAC Address'**
  String get macAddress;

  /// No description provided for @pop.
  ///
  /// In en, this message translates to:
  /// **'PoP (9-digit)'**
  String get pop;

  /// No description provided for @wifiNetwork.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Network'**
  String get wifiNetwork;

  /// No description provided for @wifiPassword.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi Password'**
  String get wifiPassword;

  /// No description provided for @startProvisioning.
  ///
  /// In en, this message translates to:
  /// **'Start Provisioning'**
  String get startProvisioning;

  /// No description provided for @online.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get online;

  /// No description provided for @offline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offline;

  /// No description provided for @device.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get device;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get error;

  /// No description provided for @members.
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get members;

  /// No description provided for @membersSubtitle.
  ///
  /// In en, this message translates to:
  /// **'People who can control this home'**
  String get membersSubtitle;

  /// No description provided for @noMembers.
  ///
  /// In en, this message translates to:
  /// **'No members yet'**
  String get noMembers;

  /// No description provided for @noMembersHint.
  ///
  /// In en, this message translates to:
  /// **'Invite someone by email to share control of this home.'**
  String get noMembersHint;

  /// No description provided for @addMember.
  ///
  /// In en, this message translates to:
  /// **'Add Member'**
  String get addMember;

  /// No description provided for @memberEmailHint.
  ///
  /// In en, this message translates to:
  /// **'member@example.com'**
  String get memberEmailHint;

  /// No description provided for @role.
  ///
  /// In en, this message translates to:
  /// **'Role'**
  String get role;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Title of the confirm dialog when removing a home member
  ///
  /// In en, this message translates to:
  /// **'Remove member'**
  String get removeMemberTitle;

  /// Confirmation body when removing a home member
  ///
  /// In en, this message translates to:
  /// **'Remove {email} from this home?'**
  String removeMemberConfirm(String email);

  /// No description provided for @roleOwner.
  ///
  /// In en, this message translates to:
  /// **'Owner'**
  String get roleOwner;

  /// No description provided for @roleAdmin.
  ///
  /// In en, this message translates to:
  /// **'Admin'**
  String get roleAdmin;

  /// No description provided for @roleMember.
  ///
  /// In en, this message translates to:
  /// **'Member'**
  String get roleMember;

  /// No description provided for @roleGuest.
  ///
  /// In en, this message translates to:
  /// **'Guest'**
  String get roleGuest;

  /// No description provided for @memberAdded.
  ///
  /// In en, this message translates to:
  /// **'{email} added'**
  String memberAdded(String email);

  /// No description provided for @memberRemoved.
  ///
  /// In en, this message translates to:
  /// **'Member removed'**
  String get memberRemoved;

  /// No description provided for @memberRoleUpdated.
  ///
  /// In en, this message translates to:
  /// **'Role updated'**
  String get memberRoleUpdated;

  /// No description provided for @emailRequired.
  ///
  /// In en, this message translates to:
  /// **'Email is required'**
  String get emailRequired;

  /// No description provided for @emailInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get emailInvalid;

  /// No description provided for @telemetry.
  ///
  /// In en, this message translates to:
  /// **'Telemetry'**
  String get telemetry;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @latestReadings.
  ///
  /// In en, this message translates to:
  /// **'Latest readings'**
  String get latestReadings;

  /// No description provided for @samples.
  ///
  /// In en, this message translates to:
  /// **'samples'**
  String get samples;

  /// No description provided for @trend.
  ///
  /// In en, this message translates to:
  /// **'Trend'**
  String get trend;

  /// No description provided for @needMoreSamples.
  ///
  /// In en, this message translates to:
  /// **'Need at least two samples to draw a trend.'**
  String get needMoreSamples;

  /// No description provided for @noTelemetryYet.
  ///
  /// In en, this message translates to:
  /// **'No telemetry recorded for this node yet.'**
  String get noTelemetryYet;

  /// No description provided for @upgradeToPremium.
  ///
  /// In en, this message translates to:
  /// **'Upgrade to Premium'**
  String get upgradeToPremium;

  /// No description provided for @upgradeToFamily.
  ///
  /// In en, this message translates to:
  /// **'Upgrade to Family'**
  String get upgradeToFamily;

  /// No description provided for @b2cPremium.
  ///
  /// In en, this message translates to:
  /// **'Premium'**
  String get b2cPremium;

  /// No description provided for @b2cFamily.
  ///
  /// In en, this message translates to:
  /// **'Family'**
  String get b2cFamily;

  /// No description provided for @b2cFree.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get b2cFree;

  /// No description provided for @payViaTelebirr.
  ///
  /// In en, this message translates to:
  /// **'Pay via Telebirr'**
  String get payViaTelebirr;

  /// No description provided for @acceptedPaymentMethods.
  ///
  /// In en, this message translates to:
  /// **'Accepted: Telebirr, CBE Birr, Cards'**
  String get acceptedPaymentMethods;

  /// No description provided for @unlimitedDevices.
  ///
  /// In en, this message translates to:
  /// **'Unlimited devices'**
  String get unlimitedDevices;

  /// No description provided for @automationsAndScenes.
  ///
  /// In en, this message translates to:
  /// **'Automations + scenes'**
  String get automationsAndScenes;

  /// No description provided for @otaUpdates.
  ///
  /// In en, this message translates to:
  /// **'OTA updates'**
  String get otaUpdates;

  /// No description provided for @energyMonitoring.
  ///
  /// In en, this message translates to:
  /// **'Energy monitoring'**
  String get energyMonitoring;

  /// No description provided for @anomalyAlerts.
  ///
  /// In en, this message translates to:
  /// **'Anomaly alerts'**
  String get anomalyAlerts;

  /// No description provided for @fiveMembersShared.
  ///
  /// In en, this message translates to:
  /// **'5 members + shared homes'**
  String get fiveMembersShared;

  /// No description provided for @prioritySupport.
  ///
  /// In en, this message translates to:
  /// **'Priority support'**
  String get prioritySupport;

  /// No description provided for @energyMonitoringNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Energy monitoring is available on SHE-R8 and SHE-R16. Your SHE-R4 device does not have a power sensor.'**
  String get energyMonitoringNotAvailable;

  /// No description provided for @todaySummary.
  ///
  /// In en, this message translates to:
  /// **'Today\'s Summary'**
  String get todaySummary;

  /// No description provided for @sevenDayHistory.
  ///
  /// In en, this message translates to:
  /// **'7-Day History'**
  String get sevenDayHistory;

  /// No description provided for @fourteenDayHistory.
  ///
  /// In en, this message translates to:
  /// **'14-Day History'**
  String get fourteenDayHistory;

  /// No description provided for @thirtyDayHistory.
  ///
  /// In en, this message translates to:
  /// **'30-Day History'**
  String get thirtyDayHistory;

  /// No description provided for @anomalyDetection.
  ///
  /// In en, this message translates to:
  /// **'Anomaly Detection'**
  String get anomalyDetection;

  /// No description provided for @monthlyProjection.
  ///
  /// In en, this message translates to:
  /// **'Monthly Projection'**
  String get monthlyProjection;

  /// No description provided for @atCurrentRate.
  ///
  /// In en, this message translates to:
  /// **'At current rate, you\'ll use'**
  String get atCurrentRate;

  /// No description provided for @thisMonth.
  ///
  /// In en, this message translates to:
  /// **'this month'**
  String get thisMonth;

  /// No description provided for @powerSpikeDetected.
  ///
  /// In en, this message translates to:
  /// **'Power spike detected'**
  String get powerSpikeDetected;

  /// No description provided for @powerConsumptionHigh.
  ///
  /// In en, this message translates to:
  /// **'Your power consumption is 3× higher than usual'**
  String get powerConsumptionHigh;

  /// No description provided for @scenesRowTitle.
  ///
  /// In en, this message translates to:
  /// **'Scenes'**
  String get scenesRowTitle;

  /// No description provided for @goodMorning.
  ///
  /// In en, this message translates to:
  /// **'Good Morning'**
  String get goodMorning;

  /// No description provided for @leavingHome.
  ///
  /// In en, this message translates to:
  /// **'Leaving Home'**
  String get leavingHome;

  /// No description provided for @movieNight.
  ///
  /// In en, this message translates to:
  /// **'Movie Night'**
  String get movieNight;

  /// No description provided for @sleepMode.
  ///
  /// In en, this message translates to:
  /// **'Sleep Mode'**
  String get sleepMode;

  /// No description provided for @voiceControl.
  ///
  /// In en, this message translates to:
  /// **'Voice Control'**
  String get voiceControl;

  /// No description provided for @heySheba.
  ///
  /// In en, this message translates to:
  /// **'Hey Sheba'**
  String get heySheba;

  /// No description provided for @voiceListening.
  ///
  /// In en, this message translates to:
  /// **'Listening...'**
  String get voiceListening;

  /// No description provided for @voiceProcessing.
  ///
  /// In en, this message translates to:
  /// **'Processing...'**
  String get voiceProcessing;

  /// No description provided for @voiceLastIntent.
  ///
  /// In en, this message translates to:
  /// **'Last Command'**
  String get voiceLastIntent;

  /// No description provided for @voiceConfidence.
  ///
  /// In en, this message translates to:
  /// **'Confidence'**
  String get voiceConfidence;

  /// No description provided for @voiceNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Voice control is available on SHE-R16 only'**
  String get voiceNotAvailable;

  /// No description provided for @selectTheme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get selectTheme;

  /// No description provided for @darkMode.
  ///
  /// In en, this message translates to:
  /// **'Dark Mode'**
  String get darkMode;

  /// No description provided for @lightMode.
  ///
  /// In en, this message translates to:
  /// **'Light Mode'**
  String get lightMode;

  /// No description provided for @systemTheme.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get systemTheme;

  /// No description provided for @useEthiopianCalendar.
  ///
  /// In en, this message translates to:
  /// **'Use Ethiopian Calendar'**
  String get useEthiopianCalendar;

  /// No description provided for @twoFactorAuth.
  ///
  /// In en, this message translates to:
  /// **'Two-Factor Authentication'**
  String get twoFactorAuth;

  /// No description provided for @mfaComingSoon.
  ///
  /// In en, this message translates to:
  /// **'Enable MFA (coming in Phase 5B)'**
  String get mfaComingSoon;

  /// No description provided for @selectLanguage.
  ///
  /// In en, this message translates to:
  /// **'Select Language'**
  String get selectLanguage;

  /// No description provided for @amharic.
  ///
  /// In en, this message translates to:
  /// **'አማርኛ (Amharic)'**
  String get amharic;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @failedToLoadDevices.
  ///
  /// In en, this message translates to:
  /// **'Failed to load devices'**
  String get failedToLoadDevices;

  /// No description provided for @cannotDeleteOwnAccount.
  ///
  /// In en, this message translates to:
  /// **'Cannot delete your own account'**
  String get cannotDeleteOwnAccount;

  /// No description provided for @weakPassword.
  ///
  /// In en, this message translates to:
  /// **'Password must be at least 12 characters with 1 uppercase, 1 lowercase, 1 digit, 1 special character'**
  String get weakPassword;

  /// No description provided for @invalidEmail.
  ///
  /// In en, this message translates to:
  /// **'Invalid email address'**
  String get invalidEmail;

  /// No description provided for @invalidPhone.
  ///
  /// In en, this message translates to:
  /// **'Ethiopian phone format: +2519XXXXXXXX or 09XXXXXXXX'**
  String get invalidPhone;

  /// No description provided for @donatedHaveAccount.
  ///
  /// In en, this message translates to:
  /// **'Already have an account? Login'**
  String get donatedHaveAccount;

  /// No description provided for @noAccountRegister.
  ///
  /// In en, this message translates to:
  /// **'Don\'t have an account? Register'**
  String get noAccountRegister;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading'**
  String get loading;

  /// No description provided for @skip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @getStarted.
  ///
  /// In en, this message translates to:
  /// **'Get Started'**
  String get getStarted;

  /// No description provided for @haveAccount.
  ///
  /// In en, this message translates to:
  /// **'I already have an account'**
  String get haveAccount;

  /// No description provided for @welcomeBack.
  ///
  /// In en, this message translates to:
  /// **'Welcome back'**
  String get welcomeBack;

  /// No description provided for @signInSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in to control your home'**
  String get signInSubtitle;

  /// No description provided for @emailOrPhone.
  ///
  /// In en, this message translates to:
  /// **'Email or phone'**
  String get emailOrPhone;

  /// No description provided for @emailHint.
  ///
  /// In en, this message translates to:
  /// **'you@example.com'**
  String get emailHint;

  /// No description provided for @forgotPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot password?'**
  String get forgotPassword;

  /// No description provided for @or.
  ///
  /// In en, this message translates to:
  /// **'or'**
  String get or;

  /// No description provided for @google.
  ///
  /// In en, this message translates to:
  /// **'Google'**
  String get google;

  /// No description provided for @apple.
  ///
  /// In en, this message translates to:
  /// **'Apple'**
  String get apple;

  /// No description provided for @noAccount.
  ///
  /// In en, this message translates to:
  /// **'Don\'t have an account?'**
  String get noAccount;

  /// No description provided for @signingIn.
  ///
  /// In en, this message translates to:
  /// **'Signing in…'**
  String get signingIn;

  /// No description provided for @ob1Title.
  ///
  /// In en, this message translates to:
  /// **'Your home, in your hand'**
  String get ob1Title;

  /// No description provided for @ob1Body.
  ///
  /// In en, this message translates to:
  /// **'Control lights, sockets and appliances from anywhere in Ethiopia.'**
  String get ob1Body;

  /// No description provided for @ob2Title.
  ///
  /// In en, this message translates to:
  /// **'Built for Ethiopian homes'**
  String get ob2Title;

  /// No description provided for @ob2Intro.
  ///
  /// In en, this message translates to:
  /// **'Everything you need to run a modern smart home.'**
  String get ob2Intro;

  /// No description provided for @ob3Title2.
  ///
  /// In en, this message translates to:
  /// **'Ready when you are'**
  String get ob3Title2;

  /// No description provided for @ob3Body2.
  ///
  /// In en, this message translates to:
  /// **'Set up your first SHE device in under two minutes.'**
  String get ob3Body2;

  /// No description provided for @featRemote.
  ///
  /// In en, this message translates to:
  /// **'Remote control'**
  String get featRemote;

  /// No description provided for @featRemoteBody.
  ///
  /// In en, this message translates to:
  /// **'Turn anything on or off from your phone'**
  String get featRemoteBody;

  /// No description provided for @featEnergyM.
  ///
  /// In en, this message translates to:
  /// **'Energy monitoring'**
  String get featEnergyM;

  /// No description provided for @featEnergyMBody.
  ///
  /// In en, this message translates to:
  /// **'See what each device costs you in ETB'**
  String get featEnergyMBody;

  /// No description provided for @featAuto.
  ///
  /// In en, this message translates to:
  /// **'Automations'**
  String get featAuto;

  /// No description provided for @featAutoBody.
  ///
  /// In en, this message translates to:
  /// **'Schedules, scenes and triggers'**
  String get featAutoBody;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get navDevices;

  /// No description provided for @navAutomations.
  ///
  /// In en, this message translates to:
  /// **'Automations'**
  String get navAutomations;

  /// No description provided for @navEnergy.
  ///
  /// In en, this message translates to:
  /// **'Energy'**
  String get navEnergy;

  /// No description provided for @navMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get navMore;

  /// No description provided for @moreTitle.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get moreTitle;

  /// No description provided for @settingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Language, server, account'**
  String get settingsSubtitle;

  /// No description provided for @notifications.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get notifications;

  /// No description provided for @unread.
  ///
  /// In en, this message translates to:
  /// **'unread'**
  String get unread;

  /// No description provided for @markAllRead.
  ///
  /// In en, this message translates to:
  /// **'Mark all read'**
  String get markAllRead;

  /// No description provided for @noNotifications.
  ///
  /// In en, this message translates to:
  /// **'No notifications yet'**
  String get noNotifications;

  /// No description provided for @activate.
  ///
  /// In en, this message translates to:
  /// **'Activate'**
  String get activate;

  /// No description provided for @otaTitle.
  ///
  /// In en, this message translates to:
  /// **'Firmware update'**
  String get otaTitle;

  /// No description provided for @otaSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Check for and install device updates'**
  String get otaSubtitle;

  /// No description provided for @otaDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get otaDevices;

  /// Headline shown while a rollout is in progress
  ///
  /// In en, this message translates to:
  /// **'Updating firmware'**
  String get otaUpdating;

  /// Body shown while a rollout is in progress
  ///
  /// In en, this message translates to:
  /// **'Version {version} is rolling out. Keep the devices powered on.'**
  String otaRollingOut(String version);

  /// No description provided for @otaUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date'**
  String get otaUpToDate;

  /// Body shown when a rollout completed
  ///
  /// In en, this message translates to:
  /// **'Every device is running {version}.'**
  String otaAllRunning(String version);

  /// No description provided for @otaNoneAvailable.
  ///
  /// In en, this message translates to:
  /// **'No firmware updates are available.'**
  String get otaNoneAvailable;

  /// Body shown when a batch exists but has not been started
  ///
  /// In en, this message translates to:
  /// **'Version {version} is ready to install.'**
  String otaReadyToInstall(String version);

  /// No description provided for @otaRolloutIncomplete.
  ///
  /// In en, this message translates to:
  /// **'The rollout did not complete.'**
  String get otaRolloutIncomplete;

  /// No description provided for @otaAdminHint.
  ///
  /// In en, this message translates to:
  /// **'An admin can start a new rollout from the admin console.'**
  String get otaAdminHint;

  /// No description provided for @otaNoDevicesTitle.
  ///
  /// In en, this message translates to:
  /// **'No devices'**
  String get otaNoDevicesTitle;

  /// No description provided for @otaNoDevicesBody.
  ///
  /// In en, this message translates to:
  /// **'Devices appear here once they report to this home.'**
  String get otaNoDevicesBody;

  /// No description provided for @otaDeviceFallback.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get otaDeviceFallback;

  /// No description provided for @otaUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get otaUnknown;

  /// Per-device line showing the installed firmware version
  ///
  /// In en, this message translates to:
  /// **'Firmware {version}'**
  String otaFirmware(String version);

  /// No description provided for @otaAbort.
  ///
  /// In en, this message translates to:
  /// **'Abort rollout'**
  String get otaAbort;

  /// Primary button that starts a rollout
  ///
  /// In en, this message translates to:
  /// **'Install {version}'**
  String otaInstall(String version);

  /// No description provided for @otaStatusUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated'**
  String get otaStatusUpdated;

  /// No description provided for @otaStatusUpdating.
  ///
  /// In en, this message translates to:
  /// **'Updating'**
  String get otaStatusUpdating;

  /// No description provided for @otaStatusWaitingApproval.
  ///
  /// In en, this message translates to:
  /// **'Waiting for approval'**
  String get otaStatusWaitingApproval;

  /// No description provided for @otaStatusApproved.
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get otaStatusApproved;

  /// No description provided for @otaStatusDeclined.
  ///
  /// In en, this message translates to:
  /// **'Declined'**
  String get otaStatusDeclined;

  /// No description provided for @otaStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get otaStatusFailed;

  /// No description provided for @otaStatusUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Up to date'**
  String get otaStatusUpToDate;

  /// No description provided for @otaUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'Update failed'**
  String get otaUpdateFailed;

  /// No description provided for @otaUpdateAborted.
  ///
  /// In en, this message translates to:
  /// **'Update aborted'**
  String get otaUpdateAborted;

  /// No description provided for @gateTitle.
  ///
  /// In en, this message translates to:
  /// **'Gate control'**
  String get gateTitle;

  /// No description provided for @gateSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Open, close or stop the gate'**
  String get gateSubtitle;

  /// No description provided for @gateOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get gateOpen;

  /// No description provided for @gateClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get gateClose;

  /// No description provided for @gateStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get gateStop;

  /// No description provided for @gateStatusOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get gateStatusOpen;

  /// No description provided for @gateStatusClosed.
  ///
  /// In en, this message translates to:
  /// **'Closed'**
  String get gateStatusClosed;

  /// No description provided for @gateStatusStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get gateStatusStopped;

  /// No description provided for @gateStatusIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get gateStatusIdle;

  /// No description provided for @gateStatusUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get gateStatusUnknown;

  /// No description provided for @gateStatusOpening.
  ///
  /// In en, this message translates to:
  /// **'Opening…'**
  String get gateStatusOpening;

  /// No description provided for @gateStatusClosing.
  ///
  /// In en, this message translates to:
  /// **'Closing…'**
  String get gateStatusClosing;

  /// No description provided for @gateStatusStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get gateStatusStopping;

  /// No description provided for @gateCurrentState.
  ///
  /// In en, this message translates to:
  /// **'Current state'**
  String get gateCurrentState;

  /// No description provided for @gateCommandQueued.
  ///
  /// In en, this message translates to:
  /// **'Command sent'**
  String get gateCommandQueued;

  /// No description provided for @gateOffline.
  ///
  /// In en, this message translates to:
  /// **'{name} is offline — the command was not sent.'**
  String gateOffline(Object name);

  /// No description provided for @gateCommandError.
  ///
  /// In en, this message translates to:
  /// **'Gate command failed: {error}'**
  String gateCommandError(Object error);

  /// No description provided for @offlineTitle.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline'**
  String get offlineTitle;

  /// No description provided for @offlineBody.
  ///
  /// In en, this message translates to:
  /// **'Showing cached data. We\'ll reconnect automatically.'**
  String get offlineBody;

  /// No description provided for @offlineRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get offlineRetry;

  /// No description provided for @offlineDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get offlineDismiss;

  /// No description provided for @queuedTitle.
  ///
  /// In en, this message translates to:
  /// **'Queued commands'**
  String get queuedTitle;

  /// No description provided for @queuedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Waiting to send when you\'re back online'**
  String get queuedSubtitle;

  /// No description provided for @queuedEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing queued'**
  String get queuedEmptyTitle;

  /// No description provided for @queuedEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Commands you send while offline wait here and go out automatically.'**
  String get queuedEmptyBody;

  /// No description provided for @queuedSendAll.
  ///
  /// In en, this message translates to:
  /// **'Send all'**
  String get queuedSendAll;

  /// No description provided for @queuedClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get queuedClear;

  /// No description provided for @errorWidgetMessage.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Restart the app if this persists.'**
  String get errorWidgetMessage;

  /// No description provided for @splashWordmark1.
  ///
  /// In en, this message translates to:
  /// **'Smart Home'**
  String get splashWordmark1;

  /// No description provided for @splashWordmark2.
  ///
  /// In en, this message translates to:
  /// **'Ethiopia'**
  String get splashWordmark2;

  /// No description provided for @mfaCodeInvalidApp.
  ///
  /// In en, this message translates to:
  /// **'That code did not match. Check your authenticator app and try the next code.'**
  String get mfaCodeInvalidApp;

  /// No description provided for @invalidCredentials.
  ///
  /// In en, this message translates to:
  /// **'Invalid email or password'**
  String get invalidCredentials;

  /// No description provided for @mfaPromptBody.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code from your authenticator app, or a 10-character recovery code if you no longer have the app.'**
  String get mfaPromptBody;

  /// No description provided for @mfaCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Code or recovery code'**
  String get mfaCodeLabel;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get signIn;

  /// No description provided for @resetPasswordTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset your password'**
  String get resetPasswordTitle;

  /// No description provided for @resetEmailHint.
  ///
  /// In en, this message translates to:
  /// **'The email you signed up with'**
  String get resetEmailHint;

  /// No description provided for @resetLinkSent.
  ///
  /// In en, this message translates to:
  /// **'If that email has an account, a reset link is on its way.'**
  String get resetLinkSent;

  /// No description provided for @passwordChanged.
  ///
  /// In en, this message translates to:
  /// **'Password changed — you can sign in now.'**
  String get passwordChanged;

  /// No description provided for @chooseNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Choose a new password'**
  String get chooseNewPassword;

  /// No description provided for @newPassword.
  ///
  /// In en, this message translates to:
  /// **'New password'**
  String get newPassword;

  /// No description provided for @confirmPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm password'**
  String get confirmPassword;

  /// No description provided for @passwordPolicyHint.
  ///
  /// In en, this message translates to:
  /// **'At least 12 characters, with uppercase, lowercase, a number and a symbol.'**
  String get passwordPolicyHint;

  /// No description provided for @pwRuleLength.
  ///
  /// In en, this message translates to:
  /// **'Password must be at least 12 characters'**
  String get pwRuleLength;

  /// No description provided for @pwRuleUppercase.
  ///
  /// In en, this message translates to:
  /// **'Password must contain an uppercase letter'**
  String get pwRuleUppercase;

  /// No description provided for @pwRuleLowercase.
  ///
  /// In en, this message translates to:
  /// **'Password must contain a lowercase letter'**
  String get pwRuleLowercase;

  /// No description provided for @pwRuleNumber.
  ///
  /// In en, this message translates to:
  /// **'Password must contain a number'**
  String get pwRuleNumber;

  /// No description provided for @pwRuleSymbol.
  ///
  /// In en, this message translates to:
  /// **'Password must contain a symbol'**
  String get pwRuleSymbol;

  /// No description provided for @pwRuleMismatch.
  ///
  /// In en, this message translates to:
  /// **'The two passwords do not match'**
  String get pwRuleMismatch;

  /// No description provided for @setPassword.
  ///
  /// In en, this message translates to:
  /// **'Set password'**
  String get setPassword;

  /// No description provided for @continueLabel.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueLabel;

  /// No description provided for @tooManyAttempts.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again later.'**
  String get tooManyAttempts;

  /// No description provided for @cannotReachServer.
  ///
  /// In en, this message translates to:
  /// **'Cannot reach server. Check your connection.'**
  String get cannotReachServer;

  /// No description provided for @loginFailed.
  ///
  /// In en, this message translates to:
  /// **'Login failed. Please try again.'**
  String get loginFailed;

  /// No description provided for @socialCancelled.
  ///
  /// In en, this message translates to:
  /// **'{provider} sign-in cancelled'**
  String socialCancelled(String provider);

  /// No description provided for @socialNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'{provider} sign-in is not available on this server'**
  String socialNotAvailable(String provider);

  /// No description provided for @socialFailed.
  ///
  /// In en, this message translates to:
  /// **'{provider} sign-in failed. Please try again.'**
  String socialFailed(String provider);

  /// No description provided for @welcomeHome.
  ///
  /// In en, this message translates to:
  /// **'Welcome Home'**
  String get welcomeHome;

  /// No description provided for @emailAddressHint.
  ///
  /// In en, this message translates to:
  /// **'Email address'**
  String get emailAddressHint;

  /// No description provided for @passwordRequired.
  ///
  /// In en, this message translates to:
  /// **'Password required'**
  String get passwordRequired;

  /// No description provided for @orContinueWith.
  ///
  /// In en, this message translates to:
  /// **'or continue with'**
  String get orContinueWith;

  /// No description provided for @createAccount.
  ///
  /// In en, this message translates to:
  /// **'Create account'**
  String get createAccount;

  /// No description provided for @footerBrand.
  ///
  /// In en, this message translates to:
  /// **'Smart Home Ethiopia • SHE'**
  String get footerBrand;

  /// No description provided for @serverLabel.
  ///
  /// In en, this message translates to:
  /// **'Server: {url}'**
  String serverLabel(String url);

  /// No description provided for @localControlNoInternet.
  ///
  /// In en, this message translates to:
  /// **'Local control (no internet)'**
  String get localControlNoInternet;

  /// No description provided for @createAccountTitle.
  ///
  /// In en, this message translates to:
  /// **'Create Account'**
  String get createAccountTitle;

  /// No description provided for @joinShe.
  ///
  /// In en, this message translates to:
  /// **'Join Smart Home Ethiopia'**
  String get joinShe;

  /// No description provided for @registerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Create your account to start controlling your home'**
  String get registerSubtitle;

  /// No description provided for @nameTooShort.
  ///
  /// In en, this message translates to:
  /// **'Name is too short'**
  String get nameTooShort;

  /// No description provided for @phoneOptional.
  ///
  /// In en, this message translates to:
  /// **'Phone (optional)'**
  String get phoneOptional;

  /// No description provided for @phoneHintFormat.
  ///
  /// In en, this message translates to:
  /// **'+2519XXXXXXXX or 09XXXXXXXX'**
  String get phoneHintFormat;

  /// No description provided for @passwordHelper.
  ///
  /// In en, this message translates to:
  /// **'Min 12 chars: 1 upper, 1 lower, 1 digit, 1 special'**
  String get passwordHelper;

  /// No description provided for @emailAlreadyRegistered.
  ///
  /// In en, this message translates to:
  /// **'Email already registered. Try logging in.'**
  String get emailAlreadyRegistered;

  /// No description provided for @registrationFailed.
  ///
  /// In en, this message translates to:
  /// **'Registration failed. Please try again.'**
  String get registrationFailed;

  /// No description provided for @alreadyHaveAccount.
  ///
  /// In en, this message translates to:
  /// **'Already have an account? '**
  String get alreadyHaveAccount;

  /// No description provided for @pwMinLength.
  ///
  /// In en, this message translates to:
  /// **'Min 12 characters'**
  String get pwMinLength;

  /// No description provided for @pwUpper.
  ///
  /// In en, this message translates to:
  /// **'Must contain 1 uppercase'**
  String get pwUpper;

  /// No description provided for @pwLower.
  ///
  /// In en, this message translates to:
  /// **'Must contain 1 lowercase'**
  String get pwLower;

  /// No description provided for @pwDigit.
  ///
  /// In en, this message translates to:
  /// **'Must contain 1 digit'**
  String get pwDigit;

  /// No description provided for @pwSpecial.
  ///
  /// In en, this message translates to:
  /// **'Must contain 1 special char'**
  String get pwSpecial;

  /// No description provided for @mfaStatusError.
  ///
  /// In en, this message translates to:
  /// **'Could not read 2FA status: {error}'**
  String mfaStatusError(String error);

  /// No description provided for @mfaEnterCode.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code from your authenticator app'**
  String get mfaEnterCode;

  /// No description provided for @mfaCodeInvalidClock.
  ///
  /// In en, this message translates to:
  /// **'That code did not match. Check your phone\'s clock, then try the next code.'**
  String get mfaCodeInvalidClock;

  /// No description provided for @mfaSetupExpired.
  ///
  /// In en, this message translates to:
  /// **'Start the setup again — the setup key expired.'**
  String get mfaSetupExpired;

  /// No description provided for @mfaAlreadyOn.
  ///
  /// In en, this message translates to:
  /// **'Two-factor authentication is already on.'**
  String get mfaAlreadyOn;

  /// No description provided for @mfaNotOn.
  ///
  /// In en, this message translates to:
  /// **'Two-factor authentication is not on.'**
  String get mfaNotOn;

  /// No description provided for @passwordIncorrect.
  ///
  /// In en, this message translates to:
  /// **'Password is incorrect.'**
  String get passwordIncorrect;

  /// No description provided for @serverError.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on the server. Please try again — if it keeps failing, the backend log has the reason.'**
  String get serverError;

  /// No description provided for @mfaTypePasswordFirst.
  ///
  /// In en, this message translates to:
  /// **'Type your password first, then press Turn off.'**
  String get mfaTypePasswordFirst;

  /// No description provided for @mfaOffTitle.
  ///
  /// In en, this message translates to:
  /// **'Add a second step when you sign in'**
  String get mfaOffTitle;

  /// No description provided for @mfaOffBody.
  ///
  /// In en, this message translates to:
  /// **'You will be asked for a 6-digit code from an authenticator app (Google Authenticator, Authy, Aegis or 1Password) in addition to your password.'**
  String get mfaOffBody;

  /// No description provided for @mfaSetUp.
  ///
  /// In en, this message translates to:
  /// **'Set up two-factor authentication'**
  String get mfaSetUp;

  /// No description provided for @mfaStep1.
  ///
  /// In en, this message translates to:
  /// **'1. Add the secret to your authenticator app'**
  String get mfaStep1;

  /// No description provided for @mfaSetupKeyManual.
  ///
  /// In en, this message translates to:
  /// **'Or type this setup key manually:'**
  String get mfaSetupKeyManual;

  /// No description provided for @setupKeyCopied.
  ///
  /// In en, this message translates to:
  /// **'Setup key copied'**
  String get setupKeyCopied;

  /// No description provided for @copySetupKey.
  ///
  /// In en, this message translates to:
  /// **'Copy setup key'**
  String get copySetupKey;

  /// No description provided for @mfaStep2.
  ///
  /// In en, this message translates to:
  /// **'2. Enter the 6-digit code it now shows'**
  String get mfaStep2;

  /// No description provided for @sixDigitCode.
  ///
  /// In en, this message translates to:
  /// **'6-digit code'**
  String get sixDigitCode;

  /// No description provided for @verifyAndTurnOn.
  ///
  /// In en, this message translates to:
  /// **'Verify and turn on'**
  String get verifyAndTurnOn;

  /// No description provided for @mfaIsOn.
  ///
  /// In en, this message translates to:
  /// **'Two-factor authentication is ON'**
  String get mfaIsOn;

  /// No description provided for @saveRecoveryCodes.
  ///
  /// In en, this message translates to:
  /// **'Save these recovery codes now'**
  String get saveRecoveryCodes;

  /// No description provided for @recoveryCodesBody.
  ///
  /// In en, this message translates to:
  /// **'They are the only way back in if you lose your phone. They will not be shown again.'**
  String get recoveryCodesBody;

  /// No description provided for @turnOffMfa.
  ///
  /// In en, this message translates to:
  /// **'Turn off two-factor authentication'**
  String get turnOffMfa;

  /// No description provided for @mfaDisableWhy.
  ///
  /// In en, this message translates to:
  /// **'Your password is required, so a stolen unlocked phone cannot quietly remove the second factor.'**
  String get mfaDisableWhy;

  /// No description provided for @manageGroup.
  ///
  /// In en, this message translates to:
  /// **'Manage group'**
  String get manageGroup;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @groupCreated.
  ///
  /// In en, this message translates to:
  /// **'{name} created · {count} device(s)'**
  String groupCreated(String name, int count);

  /// No description provided for @groupUpdated.
  ///
  /// In en, this message translates to:
  /// **'{name} updated'**
  String groupUpdated(String name);

  /// No description provided for @deleteGroupTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete group?'**
  String get deleteGroupTitle;

  /// No description provided for @deleteGroupBody.
  ///
  /// In en, this message translates to:
  /// **'This removes \"{name}\". Devices are not changed.'**
  String deleteGroupBody(String name);

  /// No description provided for @groupDeleted.
  ///
  /// In en, this message translates to:
  /// **'{name} deleted'**
  String groupDeleted(String name);

  /// No description provided for @sceneDefaultName.
  ///
  /// In en, this message translates to:
  /// **'Scene'**
  String get sceneDefaultName;

  /// No description provided for @sceneActivated.
  ///
  /// In en, this message translates to:
  /// **'{name} on · {count} device(s) updated'**
  String sceneActivated(String name, int count);

  /// No description provided for @scenePartlyApplied.
  ///
  /// In en, this message translates to:
  /// **'{name} partly applied · {ok} ok, {failedCount} failed: {failedList}'**
  String scenePartlyApplied(
      String name, int ok, int failedCount, String failedList);

  /// No description provided for @sceneActivateFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not activate {name}: {error}'**
  String sceneActivateFailed(String name, String error);

  /// No description provided for @climate.
  ///
  /// In en, this message translates to:
  /// **'Climate'**
  String get climate;

  /// No description provided for @sensors.
  ///
  /// In en, this message translates to:
  /// **'Sensors'**
  String get sensors;

  /// No description provided for @addisAbaba.
  ///
  /// In en, this message translates to:
  /// **'Addis Ababa'**
  String get addisAbaba;

  /// No description provided for @serverTimeout.
  ///
  /// In en, this message translates to:
  /// **'The server took too long to respond. Check that the backend is running and reachable.'**
  String get serverTimeout;

  /// No description provided for @serverUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check your Wi-Fi and that the backend is running.'**
  String get serverUnreachable;

  /// No description provided for @serverReturned.
  ///
  /// In en, this message translates to:
  /// **'Server returned {status}.'**
  String serverReturned(String status);

  /// No description provided for @deviceOfflineNotSent.
  ///
  /// In en, this message translates to:
  /// **'{name} is offline — the command was not sent.'**
  String deviceOfflineNotSent(String name);

  /// No description provided for @onLabel.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get onLabel;

  /// No description provided for @offLabel.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get offLabel;

  /// No description provided for @boardUnreachable.
  ///
  /// In en, this message translates to:
  /// **'board unreachable'**
  String get boardUnreachable;

  /// No description provided for @queuedLocalControlFailed.
  ///
  /// In en, this message translates to:
  /// **'Queued — local control failed: {reason}'**
  String queuedLocalControlFailed(String reason);

  /// No description provided for @couldNotReachDevice.
  ///
  /// In en, this message translates to:
  /// **'Could not reach {name}: {error}'**
  String couldNotReachDevice(String name, String error);

  /// No description provided for @renameDevice.
  ///
  /// In en, this message translates to:
  /// **'Rename device'**
  String get renameDevice;

  /// No description provided for @nameLabel.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get nameLabel;

  /// No description provided for @technicalName.
  ///
  /// In en, this message translates to:
  /// **'Technical name: {name}'**
  String technicalName(String name);

  /// No description provided for @nameCleared.
  ///
  /// In en, this message translates to:
  /// **'Name cleared'**
  String get nameCleared;

  /// No description provided for @renamedTo.
  ///
  /// In en, this message translates to:
  /// **'Renamed to \"{name}\"'**
  String renamedTo(String name);

  /// No description provided for @couldNotRename.
  ///
  /// In en, this message translates to:
  /// **'Could not rename: {error}'**
  String couldNotRename(String error);

  /// No description provided for @parentDevices.
  ///
  /// In en, this message translates to:
  /// **'Parent devices'**
  String get parentDevices;

  /// No description provided for @noHomeLoaded.
  ///
  /// In en, this message translates to:
  /// **'No home loaded yet'**
  String get noHomeLoaded;

  /// No description provided for @noHomeLoadedBody.
  ///
  /// In en, this message translates to:
  /// **'Open the dashboard once, then come back here.'**
  String get noHomeLoadedBody;

  /// No description provided for @goToDashboard.
  ///
  /// In en, this message translates to:
  /// **'Go to dashboard'**
  String get goToDashboard;

  /// No description provided for @failedToLoadDevice.
  ///
  /// In en, this message translates to:
  /// **'Failed to load device'**
  String get failedToLoadDevice;

  /// No description provided for @errorLabel.
  ///
  /// In en, this message translates to:
  /// **'Error: {error}'**
  String errorLabel(String error);

  /// No description provided for @noDevicesInBoard.
  ///
  /// In en, this message translates to:
  /// **'No devices in this board.'**
  String get noDevicesInBoard;

  /// No description provided for @failedToSwitch.
  ///
  /// In en, this message translates to:
  /// **'Failed to switch {name}'**
  String failedToSwitch(String name);

  /// No description provided for @displayName.
  ///
  /// In en, this message translates to:
  /// **'Display name'**
  String get displayName;

  /// No description provided for @leaveEmptyDefault.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use the default name'**
  String get leaveEmptyDefault;

  /// No description provided for @couldNotUploadImage.
  ///
  /// In en, this message translates to:
  /// **'Could not upload that image: {error}'**
  String couldNotUploadImage(String error);

  /// No description provided for @enterGroupName.
  ///
  /// In en, this message translates to:
  /// **'Enter a group name'**
  String get enterGroupName;

  /// No description provided for @groupName.
  ///
  /// In en, this message translates to:
  /// **'Group name'**
  String get groupName;

  /// No description provided for @iconLabel.
  ///
  /// In en, this message translates to:
  /// **'Icon'**
  String get iconLabel;

  /// No description provided for @coverImage.
  ///
  /// In en, this message translates to:
  /// **'Cover image'**
  String get coverImage;

  /// No description provided for @devicesSelected.
  ///
  /// In en, this message translates to:
  /// **'Devices ({count} selected)'**
  String devicesSelected(int count);

  /// No description provided for @noDevicesFoundHome.
  ///
  /// In en, this message translates to:
  /// **'No devices found for this home.'**
  String get noDevicesFoundHome;

  /// No description provided for @tickRelaysHint.
  ///
  /// In en, this message translates to:
  /// **'Tick the relays you want in this group.'**
  String get tickRelaysHint;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @groupTurned.
  ///
  /// In en, this message translates to:
  /// **'{name} turned {state}'**
  String groupTurned(String name, String state);

  /// No description provided for @onWord.
  ///
  /// In en, this message translates to:
  /// **'on'**
  String get onWord;

  /// No description provided for @offWord.
  ///
  /// In en, this message translates to:
  /// **'off'**
  String get offWord;

  /// No description provided for @failedWith.
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String failedWith(String error);

  /// No description provided for @deleteSceneTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete scene?'**
  String get deleteSceneTitle;

  /// No description provided for @deleteSceneBody.
  ///
  /// In en, this message translates to:
  /// **'This removes \"{name}\". Devices are not changed.'**
  String deleteSceneBody(String name);

  /// No description provided for @details.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get details;

  /// No description provided for @createScene.
  ///
  /// In en, this message translates to:
  /// **'Create Scene'**
  String get createScene;

  /// No description provided for @newScene.
  ///
  /// In en, this message translates to:
  /// **'New scene'**
  String get newScene;

  /// No description provided for @editScene.
  ///
  /// In en, this message translates to:
  /// **'Edit scene'**
  String get editScene;

  /// No description provided for @sceneName.
  ///
  /// In en, this message translates to:
  /// **'Scene name'**
  String get sceneName;

  /// No description provided for @removeImage.
  ///
  /// In en, this message translates to:
  /// **'Remove image'**
  String get removeImage;

  /// No description provided for @couldNotLoadDevices.
  ///
  /// In en, this message translates to:
  /// **'Could not load devices: {error}'**
  String couldNotLoadDevices(String error);

  /// No description provided for @couldNotLoadScenes.
  ///
  /// In en, this message translates to:
  /// **'Could not load scenes: {error}'**
  String couldNotLoadScenes(String error);

  /// No description provided for @pleaseNameScene.
  ///
  /// In en, this message translates to:
  /// **'Please give the scene a name'**
  String get pleaseNameScene;

  /// No description provided for @sceneActivatedCount.
  ///
  /// In en, this message translates to:
  /// **'{name} activated · {count} device(s)'**
  String sceneActivatedCount(String name, int count);

  /// No description provided for @sceneResultCounts.
  ///
  /// In en, this message translates to:
  /// **'{ok} ok · {failed} failed'**
  String sceneResultCounts(int ok, int failed);

  /// No description provided for @failedToLoadEnergy.
  ///
  /// In en, this message translates to:
  /// **'Failed to load energy data'**
  String get failedToLoadEnergy;

  /// No description provided for @pzemSensorHint.
  ///
  /// In en, this message translates to:
  /// **'Make sure your device has a PZEM-004T sensor (SHE-R8/R16).'**
  String get pzemSensorHint;

  /// No description provided for @energyHistoryDays.
  ///
  /// In en, this message translates to:
  /// **'Energy History ({days} days)'**
  String energyHistoryDays(int days);

  /// No description provided for @anomalySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Alerts when consumption is 3x above 7-day baseline'**
  String get anomalySubtitle;

  /// No description provided for @atCurrentRateKwh.
  ///
  /// In en, this message translates to:
  /// **'At current rate, ~{kwh} kWh this month'**
  String atCurrentRateKwh(String kwh);

  /// No description provided for @couldNotLoadGroup.
  ///
  /// In en, this message translates to:
  /// **'Could not load the group: {error}'**
  String couldNotLoadGroup(String error);

  /// No description provided for @groupNoLongerExists.
  ///
  /// In en, this message translates to:
  /// **'This group no longer exists.'**
  String get groupNoLongerExists;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['am', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'am':
      return AppLocalizationsAm();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
