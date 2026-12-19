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

  /// No description provided for @rememberMe.
  ///
  /// In en, this message translates to:
  /// **'Remember me'**
  String get rememberMe;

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

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// No description provided for @accountDetailsManaged.
  ///
  /// In en, this message translates to:
  /// **'Account details are managed by your home administrator and cannot '**
  String get accountDetailsManaged;

  /// No description provided for @activateScene.
  ///
  /// In en, this message translates to:
  /// **'Activate scene'**
  String get activateScene;

  /// No description provided for @add.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// No description provided for @addAnotherDevice.
  ///
  /// In en, this message translates to:
  /// **'Add another device'**
  String get addAnotherDevice;

  /// No description provided for @addAtLeastOneAction.
  ///
  /// In en, this message translates to:
  /// **'Add at least one action.'**
  String get addAtLeastOneAction;

  /// No description provided for @alerts.
  ///
  /// In en, this message translates to:
  /// **'Alerts'**
  String get alerts;

  /// No description provided for @alertsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Offline, firmware & health notices'**
  String get alertsSubtitle;

  /// No description provided for @apiBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'API base URL'**
  String get apiBaseUrl;

  /// No description provided for @apiBaseUrlHint.
  ///
  /// In en, this message translates to:
  /// **'http://<server-ip>:8080'**
  String get apiBaseUrlHint;

  /// No description provided for @arriveHome.
  ///
  /// In en, this message translates to:
  /// **'Arrive home'**
  String get arriveHome;

  /// No description provided for @arriveOrLeave.
  ///
  /// In en, this message translates to:
  /// **'Arrive or leave?'**
  String get arriveOrLeave;

  /// No description provided for @atEventEveryDay.
  ///
  /// In en, this message translates to:
  /// **'At {event}, every day'**
  String atEventEveryDay(String event);

  /// No description provided for @atTime.
  ///
  /// In en, this message translates to:
  /// **'At {time}'**
  String atTime(String time);

  /// No description provided for @atTimeDay.
  ///
  /// In en, this message translates to:
  /// **'At {time}, {day}'**
  String atTimeDay(String time, String day);

  /// No description provided for @autoFollowLanguage.
  ///
  /// In en, this message translates to:
  /// **'Auto (follow app language)'**
  String get autoFollowLanguage;

  /// No description provided for @automationLabel.
  ///
  /// In en, this message translates to:
  /// **'Automation'**
  String get automationLabel;

  /// No description provided for @automationName.
  ///
  /// In en, this message translates to:
  /// **'Automation name'**
  String get automationName;

  /// No description provided for @automationWillStop.
  ///
  /// In en, this message translates to:
  /// **'\"{name}\" will stop running.'**
  String automationWillStop(String name);

  /// No description provided for @availableLater.
  ///
  /// In en, this message translates to:
  /// **'Available in a later release'**
  String get availableLater;

  /// No description provided for @avatarColour.
  ///
  /// In en, this message translates to:
  /// **'Avatar colour'**
  String get avatarColour;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @boardDidNotConfirm.
  ///
  /// In en, this message translates to:
  /// **'Board did not confirm.'**
  String get boardDidNotConfirm;

  /// No description provided for @boardIp.
  ///
  /// In en, this message translates to:
  /// **'Board IP'**
  String get boardIp;

  /// No description provided for @boardIpHelper.
  ///
  /// In en, this message translates to:
  /// **'Only needed if the board is not auto-discovered (mDNS). Usually leave blank.'**
  String get boardIpHelper;

  /// No description provided for @boardIpHelperShort.
  ///
  /// In en, this message translates to:
  /// **'Only if the board is not discovered automatically.'**
  String get boardIpHelperShort;

  /// No description provided for @boardIpHint.
  ///
  /// In en, this message translates to:
  /// **'192.168.1.50'**
  String get boardIpHint;

  /// No description provided for @boardIpOptional.
  ///
  /// In en, this message translates to:
  /// **'Board IP (optional)'**
  String get boardIpOptional;

  /// No description provided for @boardNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Board not reachable'**
  String get boardNotReachable;

  /// No description provided for @boardRefusedScene.
  ///
  /// In en, this message translates to:
  /// **'Board refused the scene: {error}'**
  String boardRefusedScene(String error);

  /// No description provided for @boardRefusedSchedule.
  ///
  /// In en, this message translates to:
  /// **'Board refused the schedule: {error}'**
  String boardRefusedSchedule(String error);

  /// No description provided for @boardReportsOff.
  ///
  /// In en, this message translates to:
  /// **'The board reports OFF — no load detected on this circuit.'**
  String get boardReportsOff;

  /// No description provided for @boardSettings.
  ///
  /// In en, this message translates to:
  /// **'Board settings'**
  String get boardSettings;

  /// No description provided for @businessPlans.
  ///
  /// In en, this message translates to:
  /// **'Business plans'**
  String get businessPlans;

  /// No description provided for @businessPlansBody.
  ///
  /// In en, this message translates to:
  /// **'Business tiers are quoted per property. Contact the SHE team and we '**
  String get businessPlansBody;

  /// No description provided for @cannotReachCloud.
  ///
  /// In en, this message translates to:
  /// **'Cannot reach SHE cloud'**
  String get cannotReachCloud;

  /// No description provided for @changePassword.
  ///
  /// In en, this message translates to:
  /// **'Change password'**
  String get changePassword;

  /// No description provided for @changePin.
  ///
  /// In en, this message translates to:
  /// **'Change PIN'**
  String get changePin;

  /// No description provided for @channelsInScene.
  ///
  /// In en, this message translates to:
  /// **'Channels in the scene (leave off to skip):'**
  String get channelsInScene;

  /// No description provided for @chapaSays.
  ///
  /// In en, this message translates to:
  /// **'Chapa says: {status}'**
  String chapaSays(String status);

  /// No description provided for @chooseAPlan.
  ///
  /// In en, this message translates to:
  /// **'Choose a Plan'**
  String get chooseAPlan;

  /// No description provided for @planDetailsInPlans.
  ///
  /// In en, this message translates to:
  /// **'See the full plan details under Plans'**
  String get planDetailsInPlans;

  /// No description provided for @billedMonthly.
  ///
  /// In en, this message translates to:
  /// **'Billed monthly'**
  String get billedMonthly;

  /// No description provided for @billedAnnually.
  ///
  /// In en, this message translates to:
  /// **'Billed once a year'**
  String get billedAnnually;

  /// No description provided for @currentPlan.
  ///
  /// In en, this message translates to:
  /// **'Current plan'**
  String get currentPlan;

  /// No description provided for @chooseFromGallery.
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get chooseFromGallery;

  /// No description provided for @chooseWatchDevice.
  ///
  /// In en, this message translates to:
  /// **'Choose the device this automation watches.'**
  String get chooseWatchDevice;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @confirmItsYou.
  ///
  /// In en, this message translates to:
  /// **'Confirm it is you'**
  String get confirmItsYou;

  /// No description provided for @confirmNewPassword.
  ///
  /// In en, this message translates to:
  /// **'Confirm new password'**
  String get confirmNewPassword;

  /// No description provided for @connect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// No description provided for @contactSales.
  ///
  /// In en, this message translates to:
  /// **'Contact Sales'**
  String get contactSales;

  /// No description provided for @continuousHeyRobi.
  ///
  /// In en, this message translates to:
  /// **'Continuous \"Hey Robi\"'**
  String get continuousHeyRobi;

  /// No description provided for @control.
  ///
  /// In en, this message translates to:
  /// **'Control'**
  String get control;

  /// No description provided for @createAutomation.
  ///
  /// In en, this message translates to:
  /// **'Create Automation'**
  String get createAutomation;

  /// Live plain-language preview of the automation being built
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get automationSummary;

  /// Shown in the summary banner before a trigger is chosen
  ///
  /// In en, this message translates to:
  /// **'Choose when it starts and what it should do.'**
  String get summaryPlaceholder;

  /// No description provided for @cronLabel.
  ///
  /// In en, this message translates to:
  /// **'Cron (min hour day month weekday)'**
  String get cronLabel;

  /// No description provided for @cronNeedsFiveFields.
  ///
  /// In en, this message translates to:
  /// **'Cron needs 5 fields — minute hour day-of-month month day-of-week, '**
  String get cronNeedsFiveFields;

  /// No description provided for @cronNeedsFiveFieldsShort.
  ///
  /// In en, this message translates to:
  /// **'Needs 5 fields, e.g. \"0 6 * * *\"'**
  String get cronNeedsFiveFieldsShort;

  /// No description provided for @crossesHomeFence.
  ///
  /// In en, this message translates to:
  /// **'Runs when your phone crosses the home fence.'**
  String get crossesHomeFence;

  /// No description provided for @currentPassword.
  ///
  /// In en, this message translates to:
  /// **'Current password'**
  String get currentPassword;

  /// No description provided for @customCron.
  ///
  /// In en, this message translates to:
  /// **'Custom cron'**
  String get customCron;

  /// No description provided for @deleteAutomationBody.
  ///
  /// In en, this message translates to:
  /// **'Deleting a rule does not change devices.'**
  String get deleteAutomationBody;

  /// No description provided for @deleteAutomationTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete automation?'**
  String get deleteAutomationTitle;

  /// No description provided for @devices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get devices;

  /// No description provided for @devicesCouldNotLoad.
  ///
  /// In en, this message translates to:
  /// **'Devices could not be loaded — tap Retry above.'**
  String get devicesCouldNotLoad;

  /// No description provided for @devicesLoadFailedBody.
  ///
  /// In en, this message translates to:
  /// **'Could not load your devices, so nothing can be picked yet. '**
  String get devicesLoadFailedBody;

  /// No description provided for @disable.
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get disable;

  /// No description provided for @disabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get disabled;

  /// No description provided for @distanceLabel.
  ///
  /// In en, this message translates to:
  /// **'Distance: {meters} m'**
  String distanceLabel(int meters);

  /// No description provided for @doNothing.
  ///
  /// In en, this message translates to:
  /// **'Do nothing'**
  String get doNothing;

  /// No description provided for @doThis.
  ///
  /// In en, this message translates to:
  /// **'Do this'**
  String get doThis;

  /// No description provided for @duplicate.
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get duplicate;

  /// No description provided for @duplicated.
  ///
  /// In en, this message translates to:
  /// **'Duplicated.'**
  String get duplicated;

  /// No description provided for @editAutomation.
  ///
  /// In en, this message translates to:
  /// **'Edit automation'**
  String get editAutomation;

  /// No description provided for @enable.
  ///
  /// In en, this message translates to:
  /// **'Enable'**
  String get enable;

  /// No description provided for @enableRobi.
  ///
  /// In en, this message translates to:
  /// **'Enable Robi?'**
  String get enableRobi;

  /// No description provided for @enabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get enabled;

  /// No description provided for @enterCurrentPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter your current password'**
  String get enterCurrentPassword;

  /// No description provided for @enterPasswordResetPin.
  ///
  /// In en, this message translates to:
  /// **'Enter your account password to reset the PIN. A wrong password '**
  String get enterPasswordResetPin;

  /// No description provided for @everyActionNeedsDevice.
  ///
  /// In en, this message translates to:
  /// **'Every action needs a device — tap it to choose one.'**
  String get everyActionNeedsDevice;

  /// No description provided for @everyDay.
  ///
  /// In en, this message translates to:
  /// **'Every day'**
  String get everyDay;

  /// No description provided for @everyDayLower.
  ///
  /// In en, this message translates to:
  /// **'every day'**
  String get everyDayLower;

  /// No description provided for @exampleCommands.
  ///
  /// In en, this message translates to:
  /// **'Example Commands'**
  String get exampleCommands;

  /// No description provided for @firmware.
  ///
  /// In en, this message translates to:
  /// **'Firmware'**
  String get firmware;

  /// No description provided for @firmwareSubtitle.
  ///
  /// In en, this message translates to:
  /// **'OTA rollouts & board updates'**
  String get firmwareSubtitle;

  /// No description provided for @forgotPinReset.
  ///
  /// In en, this message translates to:
  /// **'Forgot PIN? Reset'**
  String get forgotPinReset;

  /// No description provided for @freePlanUpgrade.
  ///
  /// In en, this message translates to:
  /// **'Free plan — upgrade to Premium'**
  String get freePlanUpgrade;

  /// No description provided for @groupLabel.
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get groupLabel;

  /// No description provided for @hiddenNotShown.
  ///
  /// In en, this message translates to:
  /// **'Hidden (not shown in the list)'**
  String get hiddenNotShown;

  /// No description provided for @hideFromList.
  ///
  /// In en, this message translates to:
  /// **'Hide from list'**
  String get hideFromList;

  /// No description provided for @homeLocationSaved.
  ///
  /// In en, this message translates to:
  /// **'Home location saved'**
  String get homeLocationSaved;

  /// No description provided for @hour.
  ///
  /// In en, this message translates to:
  /// **'Hour'**
  String get hour;

  /// No description provided for @httpsOnly.
  ///
  /// In en, this message translates to:
  /// **'This build only accepts https:// and wss:// URLs'**
  String get httpsOnly;

  /// No description provided for @included.
  ///
  /// In en, this message translates to:
  /// **'Included'**
  String get included;

  /// No description provided for @initiatingPayment.
  ///
  /// In en, this message translates to:
  /// **'Initiating payment...'**
  String get initiatingPayment;

  /// No description provided for @ivePaidCheck.
  ///
  /// In en, this message translates to:
  /// **'I\'ve paid — check my subscription'**
  String get ivePaidCheck;

  /// No description provided for @lastRun.
  ///
  /// In en, this message translates to:
  /// **'Last run: {value}'**
  String lastRun(String value);

  /// No description provided for @leaveHome.
  ///
  /// In en, this message translates to:
  /// **'Leave home'**
  String get leaveHome;

  /// No description provided for @loadingDevices.
  ///
  /// In en, this message translates to:
  /// **'Loading your devices…'**
  String get loadingDevices;

  /// No description provided for @loadingProfile.
  ///
  /// In en, this message translates to:
  /// **'Loading your profile...'**
  String get loadingProfile;

  /// No description provided for @localAdminIntro.
  ///
  /// In en, this message translates to:
  /// **'These let the app reach your backend and control '**
  String get localAdminIntro;

  /// No description provided for @localAdminSaved.
  ///
  /// In en, this message translates to:
  /// **'Local admin settings saved'**
  String get localAdminSaved;

  /// No description provided for @localAdminSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Server & local Wi-Fi control'**
  String get localAdminSubtitle;

  /// No description provided for @localAdminTitle.
  ///
  /// In en, this message translates to:
  /// **'Local admin'**
  String get localAdminTitle;

  /// No description provided for @localControl.
  ///
  /// In en, this message translates to:
  /// **'Local control'**
  String get localControl;

  /// No description provided for @localControlSection.
  ///
  /// In en, this message translates to:
  /// **'Local control (offline Wi-Fi)'**
  String get localControlSection;

  /// No description provided for @localControlSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Control the board directly over Wi-Fi'**
  String get localControlSubtitle;

  /// No description provided for @localPopDigits.
  ///
  /// In en, this message translates to:
  /// **'Local control PoP (9 digits)'**
  String get localPopDigits;

  /// No description provided for @localPopLabel.
  ///
  /// In en, this message translates to:
  /// **'Local control PoP (9-digit)'**
  String get localPopLabel;

  /// No description provided for @location.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get location;

  /// No description provided for @locationPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Location permission is required'**
  String get locationPermissionRequired;

  /// No description provided for @lockCommand.
  ///
  /// In en, this message translates to:
  /// **'Lock command'**
  String get lockCommand;

  /// No description provided for @lockedConfirm.
  ///
  /// In en, this message translates to:
  /// **'Locked (confirm before running)'**
  String get lockedConfirm;

  /// No description provided for @lockedLabel.
  ///
  /// In en, this message translates to:
  /// **'Locked'**
  String get lockedLabel;

  /// No description provided for @manualNothingHint.
  ///
  /// In en, this message translates to:
  /// **'A manual automation has nothing to configure — it only runs when '**
  String get manualNothingHint;

  /// No description provided for @matchesWord.
  ///
  /// In en, this message translates to:
  /// **'matches'**
  String get matchesWord;

  /// No description provided for @memberSince.
  ///
  /// In en, this message translates to:
  /// **'Member since'**
  String get memberSince;

  /// No description provided for @membersMoreSubtitle.
  ///
  /// In en, this message translates to:
  /// **'People with access to this home'**
  String get membersMoreSubtitle;

  /// No description provided for @mfaSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add a 6-digit code when you sign in'**
  String get mfaSubtitle;

  /// No description provided for @minute.
  ///
  /// In en, this message translates to:
  /// **'Minute'**
  String get minute;

  /// No description provided for @myCommands.
  ///
  /// In en, this message translates to:
  /// **'My commands'**
  String get myCommands;

  /// No description provided for @neverRunYet.
  ///
  /// In en, this message translates to:
  /// **'Never run yet'**
  String get neverRunYet;

  /// No description provided for @newAutomation.
  ///
  /// In en, this message translates to:
  /// **'New automation'**
  String get newAutomation;

  /// No description provided for @newBoardScene.
  ///
  /// In en, this message translates to:
  /// **'New board scene'**
  String get newBoardScene;

  /// No description provided for @newBoardSchedule.
  ///
  /// In en, this message translates to:
  /// **'New board schedule'**
  String get newBoardSchedule;

  /// No description provided for @noActions.
  ///
  /// In en, this message translates to:
  /// **'No actions'**
  String get noActions;

  /// No description provided for @noAutomationsHint.
  ///
  /// In en, this message translates to:
  /// **'Create one and it runs on its own — no taps needed.'**
  String get noAutomationsHint;

  /// No description provided for @noAutomationsYet.
  ///
  /// In en, this message translates to:
  /// **'No automations yet'**
  String get noAutomationsYet;

  /// No description provided for @noDaysOneShot.
  ///
  /// In en, this message translates to:
  /// **'No days selected = one-shot (fires once).'**
  String get noDaysOneShot;

  /// No description provided for @noPlansAvailable.
  ///
  /// In en, this message translates to:
  /// **'No plans are available right now'**
  String get noPlansAvailable;

  /// No description provided for @notSetOnAccount.
  ///
  /// In en, this message translates to:
  /// **'Not set on this account'**
  String get notSetOnAccount;

  /// No description provided for @nothingToSetUp.
  ///
  /// In en, this message translates to:
  /// **'Nothing to set up'**
  String get nothingToSetUp;

  /// No description provided for @onASchedule.
  ///
  /// In en, this message translates to:
  /// **'On a schedule'**
  String get onASchedule;

  /// No description provided for @onWeekdays.
  ///
  /// In en, this message translates to:
  /// **'on weekdays'**
  String get onWeekdays;

  /// No description provided for @onWeekends.
  ///
  /// In en, this message translates to:
  /// **'on weekends'**
  String get onWeekends;

  /// No description provided for @onlyOnOffSupported.
  ///
  /// In en, this message translates to:
  /// **'Only turn on / off is supported yet'**
  String get onlyOnOffSupported;

  /// No description provided for @organisation.
  ///
  /// In en, this message translates to:
  /// **'Organisation'**
  String get organisation;

  /// No description provided for @paramLabel.
  ///
  /// In en, this message translates to:
  /// **'Param'**
  String get paramLabel;

  /// No description provided for @parentDevicesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Every board provisioned in this home'**
  String get parentDevicesSubtitle;

  /// No description provided for @passwordChangedSnack.
  ///
  /// In en, this message translates to:
  /// **'Password changed'**
  String get passwordChangedSnack;

  /// No description provided for @paymentConfirmed.
  ///
  /// In en, this message translates to:
  /// **'Payment confirmed — your plan is active'**
  String get paymentConfirmed;

  /// No description provided for @phoneNumber.
  ///
  /// In en, this message translates to:
  /// **'Phone number'**
  String get phoneNumber;

  /// No description provided for @pickTimeItRuns.
  ///
  /// In en, this message translates to:
  /// **'Pick the time it runs'**
  String get pickTimeItRuns;

  /// No description provided for @pinLabel.
  ///
  /// In en, this message translates to:
  /// **'PIN'**
  String get pinLabel;

  /// No description provided for @plan.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get plan;

  /// No description provided for @pleaseNameAutomation.
  ///
  /// In en, this message translates to:
  /// **'Please give the automation a name'**
  String get pleaseNameAutomation;

  /// No description provided for @popHelper.
  ///
  /// In en, this message translates to:
  /// **'On the device label. Lets the app control devices over Wi-Fi when the internet is down.'**
  String get popHelper;

  /// No description provided for @popHint.
  ///
  /// In en, this message translates to:
  /// **'123456789'**
  String get popHint;

  /// No description provided for @positionPhoto.
  ///
  /// In en, this message translates to:
  /// **'Position photo'**
  String get positionPhoto;

  /// No description provided for @preferences.
  ///
  /// In en, this message translates to:
  /// **'Preferences'**
  String get preferences;

  /// No description provided for @preferredLanguage.
  ///
  /// In en, this message translates to:
  /// **'Preferred language'**
  String get preferredLanguage;

  /// No description provided for @profile.
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get profile;

  /// No description provided for @profileMoreSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Your account, password & details'**
  String get profileMoreSubtitle;

  /// No description provided for @profileSubtitle.
  ///
  /// In en, this message translates to:
  /// **'View and edit your account info'**
  String get profileSubtitle;

  /// No description provided for @recentRuns.
  ///
  /// In en, this message translates to:
  /// **'Recent runs'**
  String get recentRuns;

  /// No description provided for @removePhoto.
  ///
  /// In en, this message translates to:
  /// **'Remove photo'**
  String get removePhoto;

  /// No description provided for @repeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get repeat;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @resetToDefaults.
  ///
  /// In en, this message translates to:
  /// **'Reset to defaults'**
  String get resetToDefaults;

  /// No description provided for @resetToDefaultsMsg.
  ///
  /// In en, this message translates to:
  /// **'Reset to build defaults'**
  String get resetToDefaultsMsg;

  /// No description provided for @robi.
  ///
  /// In en, this message translates to:
  /// **'Robi'**
  String get robi;

  /// No description provided for @robiContinuousBody.
  ///
  /// In en, this message translates to:
  /// **'Robi will listen continuously for \"Hey Robi\". Audio is analysed '**
  String get robiContinuousBody;

  /// No description provided for @robiContinuousFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not start continuous listening — microphone '**
  String get robiContinuousFailed;

  /// No description provided for @robiDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading speech model… {percent}%'**
  String robiDownloading(String percent);

  /// No description provided for @robiExperimentalMic.
  ///
  /// In en, this message translates to:
  /// **'Experimental: takes the mic and breaks voice commands'**
  String get robiExperimentalMic;

  /// No description provided for @robiHoldingMic.
  ///
  /// In en, this message translates to:
  /// **'Holding the microphone — in-app voice is blocked'**
  String get robiHoldingMic;

  /// No description provided for @robiListening.
  ///
  /// In en, this message translates to:
  /// **'Robi is listening for \"Hey Robi\".'**
  String get robiListening;

  /// No description provided for @robiNotificationBody.
  ///
  /// In en, this message translates to:
  /// **'Robi will show a notification you can tap to open the microphone '**
  String get robiNotificationBody;

  /// No description provided for @robiPermissionsRequired.
  ///
  /// In en, this message translates to:
  /// **'Microphone and notification permissions are required for the '**
  String get robiPermissionsRequired;

  /// No description provided for @robiReady.
  ///
  /// In en, this message translates to:
  /// **'Robi is ready. Tap the Robi notification to speak, or turn on '**
  String get robiReady;

  /// No description provided for @robiSubtitleArmed.
  ///
  /// In en, this message translates to:
  /// **'Tap the Robi notification to speak'**
  String get robiSubtitleArmed;

  /// No description provided for @robiSubtitleListening.
  ///
  /// In en, this message translates to:
  /// **'Listening for \"Hey Robi\" — in-app voice is blocked while this is on'**
  String get robiSubtitleListening;

  /// No description provided for @robiSubtitleOff.
  ///
  /// In en, this message translates to:
  /// **'Add a notification you can tap to speak'**
  String get robiSubtitleOff;

  /// No description provided for @runNow.
  ///
  /// In en, this message translates to:
  /// **'Run now'**
  String get runNow;

  /// No description provided for @runningLabel.
  ///
  /// In en, this message translates to:
  /// **'Running…'**
  String get runningLabel;

  /// No description provided for @runsWhileOpen.
  ///
  /// In en, this message translates to:
  /// **'Runs while the app is open. Stand at home when you set this.'**
  String get runsWhileOpen;

  /// No description provided for @savingLabel.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get savingLabel;

  /// No description provided for @sayAnotherCommand.
  ///
  /// In en, this message translates to:
  /// **'Say another command'**
  String get sayAnotherCommand;

  /// No description provided for @sayHint.
  ///
  /// In en, this message translates to:
  /// **'e.g. goodnight'**
  String get sayHint;

  /// No description provided for @sayLabel.
  ///
  /// In en, this message translates to:
  /// **'Say'**
  String get sayLabel;

  /// No description provided for @sceneLabel.
  ///
  /// In en, this message translates to:
  /// **'Scene'**
  String get sceneLabel;

  /// No description provided for @sceneNameExample.
  ///
  /// In en, this message translates to:
  /// **'Name (e.g. Load shed, Movie)'**
  String get sceneNameExample;

  /// No description provided for @scenes.
  ///
  /// In en, this message translates to:
  /// **'Scenes'**
  String get scenes;

  /// No description provided for @schedules.
  ///
  /// In en, this message translates to:
  /// **'Schedules'**
  String get schedules;

  /// No description provided for @scopeLabel.
  ///
  /// In en, this message translates to:
  /// **'Scope'**
  String get scopeLabel;

  /// No description provided for @security.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get security;

  /// No description provided for @selectDevice.
  ///
  /// In en, this message translates to:
  /// **'Select device'**
  String get selectDevice;

  /// No description provided for @selectTime.
  ///
  /// In en, this message translates to:
  /// **'Select time'**
  String get selectTime;

  /// No description provided for @server.
  ///
  /// In en, this message translates to:
  /// **'Server'**
  String get server;

  /// No description provided for @serverEndpoints.
  ///
  /// In en, this message translates to:
  /// **'Server endpoints'**
  String get serverEndpoints;

  /// No description provided for @serverEndpointsHint.
  ///
  /// In en, this message translates to:
  /// **'Change these when the backend moves to a new address, '**
  String get serverEndpointsHint;

  /// No description provided for @setBrightness.
  ///
  /// In en, this message translates to:
  /// **'Set brightness'**
  String get setBrightness;

  /// No description provided for @setColor.
  ///
  /// In en, this message translates to:
  /// **'Set color'**
  String get setColor;

  /// No description provided for @setConditionHint.
  ///
  /// In en, this message translates to:
  /// **'Set the condition that triggers this automation.'**
  String get setConditionHint;

  /// No description provided for @setDistanceHint.
  ///
  /// In en, this message translates to:
  /// **'Set the distance and capture the home point on the previous step. '**
  String get setDistanceHint;

  /// No description provided for @setHomeLocation.
  ///
  /// In en, this message translates to:
  /// **'Set home location to my current position'**
  String get setHomeLocation;

  /// No description provided for @setPin.
  ///
  /// In en, this message translates to:
  /// **'Set PIN'**
  String get setPin;

  /// No description provided for @showHidden.
  ///
  /// In en, this message translates to:
  /// **'Show hidden'**
  String get showHidden;

  /// No description provided for @showInList.
  ///
  /// In en, this message translates to:
  /// **'Show in list'**
  String get showInList;

  /// No description provided for @soon.
  ///
  /// In en, this message translates to:
  /// **'Soon'**
  String get soon;

  /// No description provided for @startingLabel.
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get startingLabel;

  /// No description provided for @stepperDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get stepperDetails;

  /// No description provided for @stepperThen.
  ///
  /// In en, this message translates to:
  /// **'Then'**
  String get stepperThen;

  /// No description provided for @stepperWhen.
  ///
  /// In en, this message translates to:
  /// **'When'**
  String get stepperWhen;

  /// No description provided for @stopListening.
  ///
  /// In en, this message translates to:
  /// **'Stop listening'**
  String get stopListening;

  /// No description provided for @subscription.
  ///
  /// In en, this message translates to:
  /// **'Subscription'**
  String get subscription;

  /// No description provided for @subscriptionSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Plan, billing & Premium'**
  String get subscriptionSubtitle;

  /// No description provided for @sunrise.
  ///
  /// In en, this message translates to:
  /// **'Sunrise'**
  String get sunrise;

  /// No description provided for @sunriseOrSunset.
  ///
  /// In en, this message translates to:
  /// **'Sunrise or sunset'**
  String get sunriseOrSunset;

  /// No description provided for @sunriseOrSunsetQuestion.
  ///
  /// In en, this message translates to:
  /// **'Sunrise or sunset?'**
  String get sunriseOrSunsetQuestion;

  /// No description provided for @sunset.
  ///
  /// In en, this message translates to:
  /// **'Sunset'**
  String get sunset;

  /// No description provided for @takePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take photo'**
  String get takePhoto;

  /// No description provided for @telemetryBoardsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sensor & energy history for your boards'**
  String get telemetryBoardsSubtitle;

  /// No description provided for @telemetryPickSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Pick a device to view its history'**
  String get telemetryPickSubtitle;

  /// No description provided for @tenant.
  ///
  /// In en, this message translates to:
  /// **'Tenant'**
  String get tenant;

  /// No description provided for @tenantStatus.
  ///
  /// In en, this message translates to:
  /// **'Tenant status'**
  String get tenantStatus;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @thenCaps.
  ///
  /// In en, this message translates to:
  /// **'THEN'**
  String get thenCaps;

  /// No description provided for @thenSwitch.
  ///
  /// In en, this message translates to:
  /// **'Then switch'**
  String get thenSwitch;

  /// No description provided for @triggerDeviceChange.
  ///
  /// In en, this message translates to:
  /// **'When a device changes'**
  String get triggerDeviceChange;

  /// No description provided for @triggerDeviceChangeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'e.g. lights turn on, motion detected'**
  String get triggerDeviceChangeSubtitle;

  /// No description provided for @triggerLocationSubtitle.
  ///
  /// In en, this message translates to:
  /// **'When you arrive or leave home'**
  String get triggerLocationSubtitle;

  /// No description provided for @triggerManual.
  ///
  /// In en, this message translates to:
  /// **'Manual (tap to run)'**
  String get triggerManual;

  /// No description provided for @triggerManualSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Only runs when you press Run now'**
  String get triggerManualSubtitle;

  /// No description provided for @triggerSpecificTime.
  ///
  /// In en, this message translates to:
  /// **'At a specific time'**
  String get triggerSpecificTime;

  /// No description provided for @triggerSunrise.
  ///
  /// In en, this message translates to:
  /// **'At sunrise or sunset'**
  String get triggerSunrise;

  /// No description provided for @triggerSunriseSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Runs at a fixed sunrise/sunset time'**
  String get triggerSunriseSubtitle;

  /// No description provided for @triggerTimeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a time and repeat'**
  String get triggerTimeSubtitle;

  /// No description provided for @triggerWhenI.
  ///
  /// In en, this message translates to:
  /// **'Trigger when I…'**
  String get triggerWhenI;

  /// No description provided for @turnOff.
  ///
  /// In en, this message translates to:
  /// **'Turn OFF'**
  String get turnOff;

  /// No description provided for @turnOn.
  ///
  /// In en, this message translates to:
  /// **'Turn ON'**
  String get turnOn;

  /// No description provided for @turnOnOffSwitch.
  ///
  /// In en, this message translates to:
  /// **'Turn ON (off = switch off)'**
  String get turnOnOffSwitch;

  /// No description provided for @unknownError.
  ///
  /// In en, this message translates to:
  /// **'unknown error'**
  String get unknownError;

  /// No description provided for @unlock.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get unlock;

  /// No description provided for @unlockCommand.
  ///
  /// In en, this message translates to:
  /// **'Unlock command'**
  String get unlockCommand;

  /// No description provided for @update.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// No description provided for @updatePasswordSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Update the password used to sign in'**
  String get updatePasswordSubtitle;

  /// No description provided for @upgradeTo.
  ///
  /// In en, this message translates to:
  /// **'Upgrade to {plan}'**
  String upgradeTo(String plan);

  /// No description provided for @urlsNeedScheme.
  ///
  /// In en, this message translates to:
  /// **'Both URLs must include a scheme (http:// or ws://)'**
  String get urlsNeedScheme;

  /// No description provided for @userId.
  ///
  /// In en, this message translates to:
  /// **'User ID'**
  String get userId;

  /// No description provided for @username.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get username;

  /// No description provided for @verifyingLabel.
  ///
  /// In en, this message translates to:
  /// **'Verifying…'**
  String get verifyingLabel;

  /// No description provided for @versionSubtitle.
  ///
  /// In en, this message translates to:
  /// **'SHE V3 — 3.0.0'**
  String get versionSubtitle;

  /// No description provided for @voiceAndRobi.
  ///
  /// In en, this message translates to:
  /// **'Voice & Robi'**
  String get voiceAndRobi;

  /// No description provided for @voiceCommands.
  ///
  /// In en, this message translates to:
  /// **'Voice commands'**
  String get voiceCommands;

  /// No description provided for @voiceLanguage.
  ///
  /// In en, this message translates to:
  /// **'Voice language'**
  String get voiceLanguage;

  /// No description provided for @weekdays.
  ///
  /// In en, this message translates to:
  /// **'Weekdays'**
  String get weekdays;

  /// No description provided for @weekdaysMonFri.
  ///
  /// In en, this message translates to:
  /// **'Weekdays (Mon–Fri)'**
  String get weekdaysMonFri;

  /// No description provided for @weekends.
  ///
  /// In en, this message translates to:
  /// **'Weekends'**
  String get weekends;

  /// No description provided for @weekendsSatSun.
  ///
  /// In en, this message translates to:
  /// **'Weekends (Sat–Sun)'**
  String get weekendsSatSun;

  /// No description provided for @whatTime.
  ///
  /// In en, this message translates to:
  /// **'What time?'**
  String get whatTime;

  /// No description provided for @whenCaps.
  ///
  /// In en, this message translates to:
  /// **'WHEN'**
  String get whenCaps;

  /// No description provided for @whenParamValue.
  ///
  /// In en, this message translates to:
  /// **'When {name}.{param} {comparator} {value}'**
  String whenParamValue(
      String name, String param, String comparator, String value);

  /// No description provided for @whenWord.
  ///
  /// In en, this message translates to:
  /// **'When'**
  String get whenWord;

  /// No description provided for @whenYouTapRunNow.
  ///
  /// In en, this message translates to:
  /// **'When you tap Run now'**
  String get whenYouTapRunNow;

  /// No description provided for @whichDevice.
  ///
  /// In en, this message translates to:
  /// **'Which device?'**
  String get whichDevice;

  /// No description provided for @wizardStepThen.
  ///
  /// In en, this message translates to:
  /// **'What should happen?'**
  String get wizardStepThen;

  /// No description provided for @wizardStepWhen.
  ///
  /// In en, this message translates to:
  /// **'When does this automation start?'**
  String get wizardStepWhen;

  /// No description provided for @wsBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'WebSocket base URL'**
  String get wsBaseUrl;

  /// No description provided for @wsBaseUrlHint.
  ///
  /// In en, this message translates to:
  /// **'ws://<server-ip>:8080'**
  String get wsBaseUrlHint;

  /// No description provided for @yourRole.
  ///
  /// In en, this message translates to:
  /// **'Your role'**
  String get yourRole;

  /// No description provided for @choosePlan.
  ///
  /// In en, this message translates to:
  /// **'Choose {plan}'**
  String choosePlan(String plan);

  /// No description provided for @couldNotSave.
  ///
  /// In en, this message translates to:
  /// **'Could not save: {error}'**
  String couldNotSave(String error);

  /// No description provided for @couldNotSetHomeLocation.
  ///
  /// In en, this message translates to:
  /// **'Could not set home location: {error}'**
  String couldNotSetHomeLocation(String error);

  /// No description provided for @couldNotVerify.
  ///
  /// In en, this message translates to:
  /// **'Could not verify: {error}'**
  String couldNotVerify(String error);

  /// No description provided for @devicesUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Devices unavailable: {error}'**
  String devicesUnavailable(String error);

  /// No description provided for @robiSubtitleError.
  ///
  /// In en, this message translates to:
  /// **'Not listening: {error}'**
  String robiSubtitleError(String error);

  /// No description provided for @whenDeviceTurns.
  ///
  /// In en, this message translates to:
  /// **'When {name} turns {state}'**
  String whenDeviceTurns(String name, String state);

  /// No description provided for @aDevice.
  ///
  /// In en, this message translates to:
  /// **'a device'**
  String get aDevice;

  /// No description provided for @ccDisableAutomation.
  ///
  /// In en, this message translates to:
  /// **'Disable an automation'**
  String get ccDisableAutomation;

  /// No description provided for @ccEnableAutomation.
  ///
  /// In en, this message translates to:
  /// **'Enable an automation'**
  String get ccEnableAutomation;

  /// No description provided for @ccRunAutomation.
  ///
  /// In en, this message translates to:
  /// **'Run an automation'**
  String get ccRunAutomation;

  /// No description provided for @ccRunScene.
  ///
  /// In en, this message translates to:
  /// **'Run a scene'**
  String get ccRunScene;

  /// No description provided for @ccTurnAllOff.
  ///
  /// In en, this message translates to:
  /// **'Turn OFF all'**
  String get ccTurnAllOff;

  /// No description provided for @ccTurnAllOn.
  ///
  /// In en, this message translates to:
  /// **'Turn ON all'**
  String get ccTurnAllOn;

  /// No description provided for @ccTurnOffDevice.
  ///
  /// In en, this message translates to:
  /// **'Turn OFF a device'**
  String get ccTurnOffDevice;

  /// No description provided for @ccTurnOffGroup.
  ///
  /// In en, this message translates to:
  /// **'Turn OFF a group'**
  String get ccTurnOffGroup;

  /// No description provided for @ccTurnOnDevice.
  ///
  /// In en, this message translates to:
  /// **'Turn ON a device'**
  String get ccTurnOnDevice;

  /// No description provided for @ccTurnOnGroup.
  ///
  /// In en, this message translates to:
  /// **'Turn ON a group'**
  String get ccTurnOnGroup;

  /// No description provided for @everything.
  ///
  /// In en, this message translates to:
  /// **'Everything'**
  String get everything;

  /// No description provided for @lights.
  ///
  /// In en, this message translates to:
  /// **'Lights'**
  String get lights;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @scheduleLabel.
  ///
  /// In en, this message translates to:
  /// **'Schedule'**
  String get scheduleLabel;

  /// No description provided for @sockets.
  ///
  /// In en, this message translates to:
  /// **'Sockets'**
  String get sockets;

  /// No description provided for @turnDevice.
  ///
  /// In en, this message translates to:
  /// **'turn {name} {state}'**
  String turnDevice(String name, String state);

  /// No description provided for @verifyReset.
  ///
  /// In en, this message translates to:
  /// **'Verify & reset'**
  String get verifyReset;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @whenDeviceChanges.
  ///
  /// In en, this message translates to:
  /// **'When {name} changes'**
  String whenDeviceChanges(String name);

  /// No description provided for @whenYouTapRun.
  ///
  /// In en, this message translates to:
  /// **'When you tap Run'**
  String get whenYouTapRun;

  /// No description provided for @deviceColon.
  ///
  /// In en, this message translates to:
  /// **'Device: {name}'**
  String deviceColon(String name);

  /// No description provided for @addingDeviceName.
  ///
  /// In en, this message translates to:
  /// **'Adding {name}'**
  String addingDeviceName(String name);

  /// No description provided for @networkColon.
  ///
  /// In en, this message translates to:
  /// **'Network: {ssid}'**
  String networkColon(String ssid);

  /// No description provided for @sendingWifiDetails.
  ///
  /// In en, this message translates to:
  /// **'Sending Wi-Fi details to \"{ssid}\"… {elapsed}s / {total}s'**
  String sendingWifiDetails(String ssid, String elapsed, String total);

  /// No description provided for @bluetoothErrorCode.
  ///
  /// In en, this message translates to:
  /// **'Bluetooth error {code}'**
  String bluetoothErrorCode(String code);

  /// No description provided for @noAnswerBle.
  ///
  /// In en, this message translates to:
  /// **'No answer from {device} over Bluetooth ({seconds}s). Check that the device is powered on and not still connected to another phone, then scan again.'**
  String noAnswerBle(String device, String seconds);

  /// No description provided for @couldNotConnectBle.
  ///
  /// In en, this message translates to:
  /// **'Could not connect to {device}. Make sure it is powered on, nearby, and not already connected to another phone.'**
  String couldNotConnectBle(String device);

  /// No description provided for @macSuffixMismatch.
  ///
  /// In en, this message translates to:
  /// **'This MAC ends in {suffix} but {device} advertises …{advertised}. Check the label — adding the wrong MAC binds a different device to your home.'**
  String macSuffixMismatch(String suffix, String device, String advertised);

  /// No description provided for @serverUnhealthy.
  ///
  /// In en, this message translates to:
  /// **'The server at {url} is not healthy (HTTP {code}).\n\nThe device would be told to use an address that is not working, so it would join your Wi-Fi and then never appear.'**
  String serverUnhealthy(String url, String code);

  /// No description provided for @phoneCannotReachServer.
  ///
  /// In en, this message translates to:
  /// **'This phone cannot reach {url}.\n\nThe device is about to be told where the server lives. If that address is wrong it will join your Wi-Fi and then never appear, with no way to recover except re-provisioning.\n\nCheck Settings → Server, and that this phone is on the same network as the server.'**
  String phoneCannotReachServer(String url);

  /// No description provided for @nodeAddedNotCheckedIn.
  ///
  /// In en, this message translates to:
  /// **'{node} was added to your account, but it has not checked in yet.\n\nCheck the Wi-Fi password and try again. If it still does not appear, make sure the device belongs to \"{home}\".'**
  String nodeAddedNotCheckedIn(String node, String home);

  /// No description provided for @lookingForNode.
  ///
  /// In en, this message translates to:
  /// **'Looking for the node in your home… ({attempt}/{total})'**
  String lookingForNode(String attempt, String total);

  /// No description provided for @waitingForDevice.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the device to report in… ({attempt}/{total})'**
  String waitingForDevice(String attempt, String total);

  /// No description provided for @devicesFoundCount.
  ///
  /// In en, this message translates to:
  /// **'{count} device(s) found — tap one to continue'**
  String devicesFoundCount(String count);

  /// No description provided for @noDevicesLocationOff.
  ///
  /// In en, this message translates to:
  /// **'No devices found, and Location is switched off.\n\nAndroid can hide Bluetooth scan results while Location is off — on Android 11 and older it always does. Turn Location on and scan again.\n\nIf Location is already on, check that the board is powered and that its name starts with \"{prefix}\".'**
  String noDevicesLocationOff(String prefix);

  /// No description provided for @scanFailedBluetooth.
  ///
  /// In en, this message translates to:
  /// **'Scan failed. Check that Bluetooth is on and the Nearby devices permission is granted.\n\n{error}'**
  String scanFailedBluetooth(String error);

  /// No description provided for @advertisesSuffixHelper.
  ///
  /// In en, this message translates to:
  /// **'This device advertises …{suffix} — type the full MAC from the label (the first 3 bytes are the manufacturer prefix and are not broadcast)'**
  String advertisesSuffixHelper(String suffix);

  /// No description provided for @provStepSendCreds.
  ///
  /// In en, this message translates to:
  /// **'Sending Wi-Fi credentials'**
  String get provStepSendCreds;

  /// No description provided for @provStepConfirmWifi.
  ///
  /// In en, this message translates to:
  /// **'Confirming Wi-Fi connection'**
  String get provStepConfirmWifi;

  /// No description provided for @provStepConfigureNode.
  ///
  /// In en, this message translates to:
  /// **'Configuring node association'**
  String get provStepConfigureNode;

  /// No description provided for @provStepConfirmNode.
  ///
  /// In en, this message translates to:
  /// **'Confirming node association'**
  String get provStepConfirmNode;

  /// No description provided for @provStepSetupNode.
  ///
  /// In en, this message translates to:
  /// **'Setting up the node'**
  String get provStepSetupNode;

  /// No description provided for @preparingBluetooth.
  ///
  /// In en, this message translates to:
  /// **'Preparing Bluetooth…'**
  String get preparingBluetooth;

  /// No description provided for @preparingCamera.
  ///
  /// In en, this message translates to:
  /// **'Preparing the camera…'**
  String get preparingCamera;

  /// No description provided for @scanningDevices.
  ///
  /// In en, this message translates to:
  /// **'Scanning devices…'**
  String get scanningDevices;

  /// No description provided for @noDevicesFound.
  ///
  /// In en, this message translates to:
  /// **'No devices found.'**
  String get noDevicesFound;

  /// No description provided for @deviceNamePrefix.
  ///
  /// In en, this message translates to:
  /// **'Device name prefix'**
  String get deviceNamePrefix;

  /// No description provided for @stopWaitingAndContinue.
  ///
  /// In en, this message translates to:
  /// **'Stop waiting and continue'**
  String get stopWaitingAndContinue;

  /// No description provided for @continueToDashboard.
  ///
  /// In en, this message translates to:
  /// **'Continue to dashboard'**
  String get continueToDashboard;

  /// No description provided for @openAndroidSettings.
  ///
  /// In en, this message translates to:
  /// **'Open Android settings'**
  String get openAndroidSettings;

  /// No description provided for @deviceAddedSuccessfully.
  ///
  /// In en, this message translates to:
  /// **'Device Added Successfully!!'**
  String get deviceAddedSuccessfully;

  /// No description provided for @openingDashboard.
  ///
  /// In en, this message translates to:
  /// **'Opening dashboard…'**
  String get openingDashboard;

  /// No description provided for @scanQrCodeShort.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code'**
  String get scanQrCodeShort;

  /// No description provided for @qrOrBluetooth.
  ///
  /// In en, this message translates to:
  /// **'The QR on the device label adds it in one step. Otherwise pair over Bluetooth:'**
  String get qrOrBluetooth;

  /// No description provided for @changePrefix.
  ///
  /// In en, this message translates to:
  /// **'Change prefix'**
  String get changePrefix;

  /// No description provided for @scanningDots.
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get scanningDots;

  /// No description provided for @scanButton.
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get scanButton;

  /// No description provided for @popIntro.
  ///
  /// In en, this message translates to:
  /// **'Enter the proof of possession (PoP) for this device. It is the 9-digit code printed on the device label or QR code.'**
  String get popIntro;

  /// No description provided for @proofOfPossession.
  ///
  /// In en, this message translates to:
  /// **'Proof of possession'**
  String get proofOfPossession;

  /// No description provided for @macNextHint.
  ///
  /// In en, this message translates to:
  /// **'Next you will be asked for the device MAC address. Have the label handy, or scan the QR code instead.'**
  String get macNextHint;

  /// No description provided for @scanQrInstead.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code instead'**
  String get scanQrInstead;

  /// No description provided for @macFromQrHelper.
  ///
  /// In en, this message translates to:
  /// **'Read from the QR code on the device label.'**
  String get macFromQrHelper;

  /// No description provided for @enterDifferentMac.
  ///
  /// In en, this message translates to:
  /// **'Enter a different MAC'**
  String get enterDifferentMac;

  /// No description provided for @typeFullMac.
  ///
  /// In en, this message translates to:
  /// **'Type the full 12-digit MAC printed on the device label'**
  String get typeFullMac;

  /// No description provided for @needsAll12Hex.
  ///
  /// In en, this message translates to:
  /// **'Needs all 12 hex digits'**
  String get needsAll12Hex;

  /// No description provided for @noQrMacNote.
  ///
  /// In en, this message translates to:
  /// **'No QR code was scanned, so SHE cannot read the address off the device — this is the only way to bind the right board to your home.'**
  String get noQrMacNote;

  /// No description provided for @modelLabel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get modelLabel;

  /// No description provided for @homeNameFallback.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get homeNameFallback;

  /// No description provided for @homeHelper.
  ///
  /// In en, this message translates to:
  /// **'Add the device to the home it was factory-registered to — the backend addresses it by home, so a mismatch means commands never reach it.'**
  String get homeHelper;

  /// No description provided for @networkNameSsid.
  ///
  /// In en, this message translates to:
  /// **'Network name (SSID)'**
  String get networkNameSsid;

  /// No description provided for @ssidTapHint.
  ///
  /// In en, this message translates to:
  /// **'Tap a network below, or type a hidden one'**
  String get ssidTapHint;

  /// No description provided for @refreshNetworks.
  ///
  /// In en, this message translates to:
  /// **'Refresh the network list'**
  String get refreshNetworks;

  /// No description provided for @noNetworksYet.
  ///
  /// In en, this message translates to:
  /// **'No networks found. If yours is hidden, type its name above — otherwise tap refresh.'**
  String get noNetworksYet;

  /// No description provided for @couldNotRefreshNetworks.
  ///
  /// In en, this message translates to:
  /// **'Could not refresh the list. Tap the button to try again.'**
  String get couldNotRefreshNetworks;

  /// No description provided for @noNetworksFoundYet.
  ///
  /// In en, this message translates to:
  /// **'No networks found yet — try again in a moment.'**
  String get noNetworksFoundYet;

  /// No description provided for @provisionButton.
  ///
  /// In en, this message translates to:
  /// **'Provision'**
  String get provisionButton;

  /// No description provided for @unnamedNetwork.
  ///
  /// In en, this message translates to:
  /// **'(unnamed)'**
  String get unnamedNetwork;

  /// No description provided for @openingCamera.
  ///
  /// In en, this message translates to:
  /// **'Opening the camera…'**
  String get openingCamera;

  /// No description provided for @cameraPermissionNeeded.
  ///
  /// In en, this message translates to:
  /// **'SHE needs the camera permission to read the QR code on the device label. Allow the camera for this app in Android Settings, then try again.'**
  String get cameraPermissionNeeded;

  /// No description provided for @qrNoPop.
  ///
  /// In en, this message translates to:
  /// **'That QR code has no proof of possession — enter the 9-digit code printed on the label.'**
  String get qrNoPop;

  /// No description provided for @qrNoName.
  ///
  /// In en, this message translates to:
  /// **'That QR code has no device name. Scan for Bluetooth devices below and pick yours — the proof of possession you scanned has been filled in.'**
  String get qrNoName;

  /// No description provided for @qrNotProvCode.
  ///
  /// In en, this message translates to:
  /// **'That QR code is not a device provisioning code. Scan the sticker on the device enclosure.'**
  String get qrNotProvCode;

  /// No description provided for @popMustBe9Digits.
  ///
  /// In en, this message translates to:
  /// **'PoP must be the 9-digit code printed on the device label or QR.'**
  String get popMustBe9Digits;

  /// No description provided for @verifyingPop.
  ///
  /// In en, this message translates to:
  /// **'Verifying proof of possession…'**
  String get verifyingPop;

  /// No description provided for @incorrectPop.
  ///
  /// In en, this message translates to:
  /// **'Incorrect proof of possession. Check the 9-digit code on the device label and try again.'**
  String get incorrectPop;

  /// No description provided for @fullMacNeeded.
  ///
  /// In en, this message translates to:
  /// **'Enter the full 12-digit MAC (AA:BB:CC:DD:EE:FF) from the device label. The last 3 bytes alone are not enough.'**
  String get fullMacNeeded;

  /// No description provided for @selectWifiHint.
  ///
  /// In en, this message translates to:
  /// **'Select a Wi-Fi network, or type the name of your hidden network.'**
  String get selectWifiHint;

  /// No description provided for @checkingServer.
  ///
  /// In en, this message translates to:
  /// **'Checking the server address…'**
  String get checkingServer;

  /// No description provided for @couldNotAddDevice.
  ///
  /// In en, this message translates to:
  /// **'Could not add the device to your account. Please try again.'**
  String get couldNotAddDevice;

  /// No description provided for @somethingWentWrong.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong while adding the device. Please try again.'**
  String get somethingWentWrong;

  /// No description provided for @proofOfPossessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Proof of Possession'**
  String get proofOfPossessionTitle;

  /// No description provided for @deviceDetailsTitle.
  ///
  /// In en, this message translates to:
  /// **'Device Details'**
  String get deviceDetailsTitle;

  /// No description provided for @addingDeviceTitle.
  ///
  /// In en, this message translates to:
  /// **'Adding Device'**
  String get addingDeviceTitle;

  /// No description provided for @theSelectedHome.
  ///
  /// In en, this message translates to:
  /// **'the selected home'**
  String get theSelectedHome;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @scanDeviceQr.
  ///
  /// In en, this message translates to:
  /// **'Scan device QR'**
  String get scanDeviceQr;

  /// No description provided for @popHint9.
  ///
  /// In en, this message translates to:
  /// **'123456789'**
  String get popHint9;

  /// No description provided for @macHintExample.
  ///
  /// In en, this message translates to:
  /// **'AA:BB:CC:DD:EE:FF'**
  String get macHintExample;

  /// No description provided for @passwordDots.
  ///
  /// In en, this message translates to:
  /// **'••••••••'**
  String get passwordDots;

  /// No description provided for @energyTodayAggregated.
  ///
  /// In en, this message translates to:
  /// **'Today · aggregated across boards'**
  String get energyTodayAggregated;

  /// No description provided for @energyToday.
  ///
  /// In en, this message translates to:
  /// **'Energy today'**
  String get energyToday;

  /// No description provided for @thisWeek.
  ///
  /// In en, this message translates to:
  /// **'This week'**
  String get thisWeek;

  /// No description provided for @boardsCount.
  ///
  /// In en, this message translates to:
  /// **'Boards'**
  String get boardsCount;

  /// No description provided for @noBoardReadingsYet.
  ///
  /// In en, this message translates to:
  /// **'No per-board readings yet. Tap a board to see its own energy history.'**
  String get noBoardReadingsYet;

  /// No description provided for @last7Days.
  ///
  /// In en, this message translates to:
  /// **'Last 7 days'**
  String get last7Days;

  /// No description provided for @perBoard.
  ///
  /// In en, this message translates to:
  /// **'Per board'**
  String get perBoard;

  /// No description provided for @noBoardsYet.
  ///
  /// In en, this message translates to:
  /// **'No boards yet.'**
  String get noBoardsYet;

  /// No description provided for @energyUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Energy unavailable'**
  String get energyUnavailable;

  /// No description provided for @energyLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get energyLoading;

  /// No description provided for @energyPhase4Live.
  ///
  /// In en, this message translates to:
  /// **'Live metrics available — Phase 4'**
  String get energyPhase4Live;

  /// No description provided for @energyPhase4Soon.
  ///
  /// In en, this message translates to:
  /// **'Phase 4 — per-home aggregation coming soon'**
  String get energyPhase4Soon;

  /// No description provided for @filterSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get filterSystem;

  /// No description provided for @filterDevices.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get filterDevices;

  /// No description provided for @filterSecurity.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get filterSecurity;

  /// No description provided for @nothingInFilter.
  ///
  /// In en, this message translates to:
  /// **'Nothing in this filter'**
  String get nothingInFilter;

  /// No description provided for @notificationsHintAll.
  ///
  /// In en, this message translates to:
  /// **'Device, energy and security alerts will appear here.'**
  String get notificationsHintAll;

  /// No description provided for @notificationsHintFiltered.
  ///
  /// In en, this message translates to:
  /// **'Try a different category.'**
  String get notificationsHintFiltered;

  /// No description provided for @allLabel.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get allLabel;

  /// No description provided for @prefixHint.
  ///
  /// In en, this message translates to:
  /// **'SHE-'**
  String get prefixHint;

  /// No description provided for @gotIt.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get gotIt;

  /// No description provided for @availableOnPlan.
  ///
  /// In en, this message translates to:
  /// **'Available on the {plan} plan.'**
  String availableOnPlan(String plan);

  /// No description provided for @boardScenes.
  ///
  /// In en, this message translates to:
  /// **'Board scenes'**
  String get boardScenes;

  /// No description provided for @boardScenesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} · one tap, no internet needed'**
  String boardScenesCount(String count);

  /// No description provided for @noBoardScenes.
  ///
  /// In en, this message translates to:
  /// **'No board scenes'**
  String get noBoardScenes;

  /// No description provided for @noBoardScenesBody.
  ///
  /// In en, this message translates to:
  /// **'A board scene stores channel states on the board itself and applies them with one tap — internet or not.'**
  String get noBoardScenesBody;

  /// No description provided for @boardSchedules.
  ///
  /// In en, this message translates to:
  /// **'Board schedules'**
  String get boardSchedules;

  /// No description provided for @boardSchedulesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} · run on the board, no internet needed'**
  String boardSchedulesCount(String count);

  /// No description provided for @noBoardSchedules.
  ///
  /// In en, this message translates to:
  /// **'No board schedules'**
  String get noBoardSchedules;

  /// No description provided for @noBoardSchedulesBody.
  ///
  /// In en, this message translates to:
  /// **'Schedules you add here are stored on the board itself and keep running through internet outages.'**
  String get noBoardSchedulesBody;

  /// No description provided for @holdToSpeakSemantics.
  ///
  /// In en, this message translates to:
  /// **'Voice control — hold to speak'**
  String get holdToSpeakSemantics;

  /// No description provided for @heard.
  ///
  /// In en, this message translates to:
  /// **'Heard'**
  String get heard;

  /// No description provided for @trySaying.
  ///
  /// In en, this message translates to:
  /// **'Try saying'**
  String get trySaying;

  /// No description provided for @trySayingBody.
  ///
  /// In en, this message translates to:
  /// **'turn on socket 1 · turn off light 2 · switch on socket 1 · turn on the living room'**
  String get trySayingBody;

  /// No description provided for @amharicNotSupported.
  ///
  /// In en, this message translates to:
  /// **'Amharic may not be supported'**
  String get amharicNotSupported;

  /// No description provided for @amharicNotSupportedBody.
  ///
  /// In en, this message translates to:
  /// **'This phone does not list an Amharic recognizer. Robi will still try; if nothing is understood, install an Amharic speech pack or switch the app to English.'**
  String get amharicNotSupportedBody;

  /// No description provided for @howThisWorks.
  ///
  /// In en, this message translates to:
  /// **'How this works'**
  String get howThisWorks;

  /// No description provided for @howThisWorksBody.
  ///
  /// In en, this message translates to:
  /// **'Recognition runs on this phone, then the command goes to your board over the same API the app uses. So it works on every model — including the R24, which has no microphone.'**
  String get howThisWorksBody;

  /// No description provided for @allOn.
  ///
  /// In en, this message translates to:
  /// **'All on'**
  String get allOn;

  /// No description provided for @allOff.
  ///
  /// In en, this message translates to:
  /// **'All off'**
  String get allOff;

  /// No description provided for @devicesInGroup.
  ///
  /// In en, this message translates to:
  /// **'Devices in this group'**
  String get devicesInGroup;

  /// No description provided for @serverUpdated.
  ///
  /// In en, this message translates to:
  /// **'Server updated'**
  String get serverUpdated;

  /// No description provided for @brightnessLabel.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get brightnessLabel;

  /// No description provided for @speedLabel.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get speedLabel;

  /// No description provided for @onBadge.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get onBadge;

  /// No description provided for @offBadge.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get offBadge;

  /// No description provided for @myDevices.
  ///
  /// In en, this message translates to:
  /// **'My Devices'**
  String get myDevices;

  /// No description provided for @hide.
  ///
  /// In en, this message translates to:
  /// **'Hide'**
  String get hide;

  /// No description provided for @viewAll.
  ///
  /// In en, this message translates to:
  /// **'View all'**
  String get viewAll;

  /// No description provided for @groupsLabel.
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get groupsLabel;

  /// No description provided for @newLabel.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get newLabel;

  /// No description provided for @checkConnection.
  ///
  /// In en, this message translates to:
  /// **'Check your internet connection and try again.'**
  String get checkConnection;

  /// No description provided for @temperature.
  ///
  /// In en, this message translates to:
  /// **'Temperature'**
  String get temperature;

  /// No description provided for @humidity.
  ///
  /// In en, this message translates to:
  /// **'Humidity'**
  String get humidity;

  /// No description provided for @soilMoisture.
  ///
  /// In en, this message translates to:
  /// **'Soil moisture'**
  String get soilMoisture;

  /// No description provided for @co2Label.
  ///
  /// In en, this message translates to:
  /// **'CO₂'**
  String get co2Label;

  /// No description provided for @coLabel.
  ///
  /// In en, this message translates to:
  /// **'CO'**
  String get coLabel;

  /// No description provided for @alcoholLabel.
  ///
  /// In en, this message translates to:
  /// **'Alcohol'**
  String get alcoholLabel;

  /// No description provided for @queuedWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting to send when you\'re back online'**
  String get queuedWaiting;

  /// No description provided for @queuedCountWaiting.
  ///
  /// In en, this message translates to:
  /// **'{count} waiting to send'**
  String queuedCountWaiting(String count);

  /// No description provided for @voiceHoldSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Hold to speak, release to send'**
  String get voiceHoldSubtitle;

  /// No description provided for @robiCommandsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Everything you can say to Robi'**
  String get robiCommandsSubtitle;

  /// No description provided for @englishLabel.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get englishLabel;

  /// No description provided for @shePlan.
  ///
  /// In en, this message translates to:
  /// **'SHE {plan}'**
  String shePlan(String plan);

  /// No description provided for @googleLabel.
  ///
  /// In en, this message translates to:
  /// **'Google'**
  String get googleLabel;

  /// No description provided for @appleLabel.
  ///
  /// In en, this message translates to:
  /// **'Apple'**
  String get appleLabel;

  /// No description provided for @telebirr.
  ///
  /// In en, this message translates to:
  /// **'Telebirr'**
  String get telebirr;

  /// No description provided for @cbeBirr.
  ///
  /// In en, this message translates to:
  /// **'CBE Birr'**
  String get cbeBirr;

  /// No description provided for @cardsLabel.
  ///
  /// In en, this message translates to:
  /// **'Cards'**
  String get cardsLabel;

  /// No description provided for @cannotLoadScene.
  ///
  /// In en, this message translates to:
  /// **'Cannot load this scene'**
  String get cannotLoadScene;

  /// No description provided for @sceneNotFound.
  ///
  /// In en, this message translates to:
  /// **'Scene not found'**
  String get sceneNotFound;

  /// No description provided for @sceneNotFoundBody.
  ///
  /// In en, this message translates to:
  /// **'It may have been deleted. Pull back to refresh the list.'**
  String get sceneNotFoundBody;

  /// No description provided for @backToScenes.
  ///
  /// In en, this message translates to:
  /// **'Back to Scenes'**
  String get backToScenes;

  /// No description provided for @scenesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'One tap sets a whole mood'**
  String get scenesSubtitle;

  /// No description provided for @powerLabel.
  ///
  /// In en, this message translates to:
  /// **'Power'**
  String get powerLabel;

  /// No description provided for @actionNumber.
  ///
  /// In en, this message translates to:
  /// **'Action {n}'**
  String actionNumber(String n);

  /// No description provided for @searchDevices.
  ///
  /// In en, this message translates to:
  /// **'Search devices…'**
  String get searchDevices;

  /// No description provided for @automationWord.
  ///
  /// In en, this message translates to:
  /// **'Automation'**
  String get automationWord;

  /// No description provided for @enabledCount.
  ///
  /// In en, this message translates to:
  /// **'{enabled}/{total} enabled'**
  String enabledCount(String enabled, String total);

  /// No description provided for @torch.
  ///
  /// In en, this message translates to:
  /// **'Torch'**
  String get torch;

  /// No description provided for @planNoFeature.
  ///
  /// In en, this message translates to:
  /// **'Your current plan doesn\'t include {name}.'**
  String planNoFeature(String name);

  /// No description provided for @planLimitReached.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached your plan\'s limit for {name} ({used} of {limit}).'**
  String planLimitReached(String name, String used, String limit);

  /// No description provided for @planLimitReachedPlain.
  ///
  /// In en, this message translates to:
  /// **'You\'ve reached your plan\'s limit for {name}.'**
  String planLimitReachedPlain(String name);

  /// No description provided for @featureRestricted.
  ///
  /// In en, this message translates to:
  /// **'{name} is currently restricted on your account. Contact support if that looks wrong.'**
  String featureRestricted(String name);

  /// No description provided for @featureUnavailableNow.
  ///
  /// In en, this message translates to:
  /// **'{name} isn\'t available right now.'**
  String featureUnavailableNow(String name);

  /// No description provided for @cards.
  ///
  /// In en, this message translates to:
  /// **'Cards'**
  String get cards;

  /// No description provided for @operatorIs.
  ///
  /// In en, this message translates to:
  /// **'is'**
  String get operatorIs;

  /// No description provided for @operatorIsNot.
  ///
  /// In en, this message translates to:
  /// **'is not'**
  String get operatorIsNot;

  /// No description provided for @yourPlan.
  ///
  /// In en, this message translates to:
  /// **'Your plan'**
  String get yourPlan;

  /// No description provided for @planRenewsOn.
  ///
  /// In en, this message translates to:
  /// **'Renews {date}'**
  String planRenewsOn(String date);

  /// No description provided for @planExpiresOn.
  ///
  /// In en, this message translates to:
  /// **'Expires {date}'**
  String planExpiresOn(String date);

  /// No description provided for @planStatusFree.
  ///
  /// In en, this message translates to:
  /// **'Free plan'**
  String get planStatusFree;

  /// No description provided for @planStatusActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get planStatusActive;

  /// No description provided for @planStatusTrialing.
  ///
  /// In en, this message translates to:
  /// **'Trial'**
  String get planStatusTrialing;

  /// No description provided for @planStatusPastDue.
  ///
  /// In en, this message translates to:
  /// **'Payment past due'**
  String get planStatusPastDue;

  /// No description provided for @planStatusCanceled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get planStatusCanceled;

  /// No description provided for @planStatusExpired.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get planStatusExpired;

  /// No description provided for @planStatusPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get planStatusPaused;

  /// No description provided for @planUsage.
  ///
  /// In en, this message translates to:
  /// **'Usage'**
  String get planUsage;

  /// No description provided for @automations.
  ///
  /// In en, this message translates to:
  /// **'Automations'**
  String get automations;

  /// No description provided for @homes.
  ///
  /// In en, this message translates to:
  /// **'Homes'**
  String get homes;

  /// No description provided for @planQuotaUnlimited.
  ///
  /// In en, this message translates to:
  /// **'Unlimited'**
  String get planQuotaUnlimited;

  /// No description provided for @planQuotaUsedOfLimit.
  ///
  /// In en, this message translates to:
  /// **'{used} / {limit}'**
  String planQuotaUsedOfLimit(String used, String limit);

  /// No description provided for @upgrade.
  ///
  /// In en, this message translates to:
  /// **'Upgrade'**
  String get upgrade;

  /// No description provided for @viewPlans.
  ///
  /// In en, this message translates to:
  /// **'View plans'**
  String get viewPlans;

  /// No description provided for @energyLockedTitle.
  ///
  /// In en, this message translates to:
  /// **'Energy monitoring'**
  String get energyLockedTitle;

  /// No description provided for @energyLockedBody.
  ///
  /// In en, this message translates to:
  /// **'Your current plan doesn\'t include energy monitoring.'**
  String get energyLockedBody;

  /// No description provided for @featureScenes.
  ///
  /// In en, this message translates to:
  /// **'scenes'**
  String get featureScenes;

  /// No description provided for @featureDevices.
  ///
  /// In en, this message translates to:
  /// **'devices'**
  String get featureDevices;

  /// No description provided for @featureMembers.
  ///
  /// In en, this message translates to:
  /// **'members'**
  String get featureMembers;

  /// No description provided for @featureWakeWord.
  ///
  /// In en, this message translates to:
  /// **'the hands-free wake word'**
  String get featureWakeWord;

  /// No description provided for @featureVoiceControl.
  ///
  /// In en, this message translates to:
  /// **'voice control'**
  String get featureVoiceControl;

  /// No description provided for @featureBackgroundListening.
  ///
  /// In en, this message translates to:
  /// **'always-on listening'**
  String get featureBackgroundListening;

  /// No description provided for @featureCustomCommands.
  ///
  /// In en, this message translates to:
  /// **'custom voice commands'**
  String get featureCustomCommands;

  /// No description provided for @featureEnergyMonitoring.
  ///
  /// In en, this message translates to:
  /// **'energy monitoring'**
  String get featureEnergyMonitoring;

  /// No description provided for @planGrants.
  ///
  /// In en, this message translates to:
  /// **'Active bonuses'**
  String get planGrants;

  /// No description provided for @planBonus.
  ///
  /// In en, this message translates to:
  /// **'Bonus'**
  String get planBonus;

  /// No description provided for @planGift.
  ///
  /// In en, this message translates to:
  /// **'Gift'**
  String get planGift;

  /// No description provided for @planGrantUntil.
  ///
  /// In en, this message translates to:
  /// **'until {date}'**
  String planGrantUntil(String date);

  /// No description provided for @planQuotaOverTitle.
  ///
  /// In en, this message translates to:
  /// **'Over your plan limit'**
  String get planQuotaOverTitle;

  /// No description provided for @planQuotaOverUntil.
  ///
  /// In en, this message translates to:
  /// **'The excess pauses on {date}.'**
  String planQuotaOverUntil(String date);

  /// No description provided for @planQuotaChooseCta.
  ///
  /// In en, this message translates to:
  /// **'Choose what stays active'**
  String get planQuotaChooseCta;

  /// No description provided for @quotaKeepersTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose what stays active'**
  String get quotaKeepersTitle;

  /// No description provided for @quotaKeepersHint.
  ///
  /// In en, this message translates to:
  /// **'Unchecked resources pause when the grace window ends. Nothing is deleted — upgrading, a bonus or deleting others brings them back.'**
  String get quotaKeepersHint;

  /// No description provided for @quotaKeepersSelected.
  ///
  /// In en, this message translates to:
  /// **'{count} / {limit} selected'**
  String quotaKeepersSelected(String count, String limit);

  /// No description provided for @quotaKeepersSave.
  ///
  /// In en, this message translates to:
  /// **'Save choices'**
  String get quotaKeepersSave;

  /// No description provided for @quotaKeepersSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved — your choices apply immediately'**
  String get quotaKeepersSaved;

  /// No description provided for @quotaKeepersFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save — try again'**
  String get quotaKeepersFailed;

  /// No description provided for @quotaPausedBadge.
  ///
  /// In en, this message translates to:
  /// **'paused'**
  String get quotaPausedBadge;

  /// No description provided for @quotaKeeperBadge.
  ///
  /// In en, this message translates to:
  /// **'keeping'**
  String get quotaKeeperBadge;

  /// No description provided for @quotaPausedCount.
  ///
  /// In en, this message translates to:
  /// **'{n} paused'**
  String quotaPausedCount(String n);

  /// No description provided for @quotaAllWithin.
  ///
  /// In en, this message translates to:
  /// **'You\'re within your plan — nothing to choose.'**
  String get quotaAllWithin;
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
