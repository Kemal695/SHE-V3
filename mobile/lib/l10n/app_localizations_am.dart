// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Amharic (`am`).
class AppLocalizationsAm extends AppLocalizations {
  AppLocalizationsAm([String locale = 'am']) : super(locale);

  @override
  String get appTitle => 'ስማርት መኖር ኢትዮጵያ';

  @override
  String get login => 'ግባ';

  @override
  String get register => 'ተመዝገብ';

  @override
  String get email => 'ኢሜይል';

  @override
  String get password => 'የይለፍ ቃል';

  @override
  String get fullName => 'ሙሉ ስም';

  @override
  String get phone => 'ስልክ ቁጥር';

  @override
  String get dashboard => 'የእኔ ቤት';

  @override
  String get addDevice => 'መሣሪያ ጨምር';

  @override
  String get settings => 'ቅንብሮች';

  @override
  String get logout => 'ውጣ';

  @override
  String get language => 'ቋንቋ';

  @override
  String get energy => 'ኃይል';

  @override
  String get currentPower => 'አሁን ያለው ኃይል';

  @override
  String get cost => 'ወጪ';

  @override
  String get noDevices => 'እስካሁን ምንም መሣሪያ የለም';

  @override
  String get addFirstDevice => 'የመጀመሪያዎን SHE መሣሪያ ይጨምሩ';

  @override
  String get provisioning => 'መሣሪያ ጨምር';

  @override
  String get scanQrCode => 'በመሣሪያው ላይ ያለውን QR ኮድ ይቃኙ';

  @override
  String get macAddress => 'MAC አድራሻ';

  @override
  String get pop => 'PoP (9-አሃዝ)';

  @override
  String get wifiNetwork => 'የዋይፋይ ኔትወርክ';

  @override
  String get wifiPassword => 'የዋይፋይ የይለፍ ቃል';

  @override
  String get startProvisioning => 'ማዋቀር ይጀምሩ';

  @override
  String get online => 'መስመር ላይ';

  @override
  String get offline => 'መስመር ውጭ';

  @override
  String get device => 'መሣሪያ';

  @override
  String get error => 'ስህተት';

  @override
  String get members => 'አባላት';

  @override
  String get membersSubtitle => 'ይህንን ቤት መቆጣጠር የሚችሉ ሰዎች';

  @override
  String get noMembers => 'እስካሁን ምንም አባል የለም';

  @override
  String get noMembersHint => 'የዚህን ቤት ቁጥጥር ለማጋራት ሰው በኢሜይል ይጋብዙ።';

  @override
  String get addMember => 'አባል ጨምር';

  @override
  String get memberEmailHint => 'member@example.com';

  @override
  String get role => 'ሚና';

  @override
  String get remove => 'አስወግድ';

  @override
  String get cancel => 'ሰርዝ';

  @override
  String get save => 'አስቀምጥ';

  @override
  String get removeMemberTitle => 'አባል አስወግድ';

  @override
  String removeMemberConfirm(String email) {
    return '$email ከዚህ ቤት ይወገድ?';
  }

  @override
  String get roleOwner => 'ባለቤት';

  @override
  String get roleAdmin => 'አስተዳዳሪ';

  @override
  String get roleMember => 'አባል';

  @override
  String get roleGuest => 'እንግዳ';

  @override
  String memberAdded(String email) {
    return '$email ተጨምሯል';
  }

  @override
  String get memberRemoved => 'አባል ተወግዷል';

  @override
  String get memberRoleUpdated => 'ሚና ተዘምኗል';

  @override
  String get emailRequired => 'ኢሜይል ያስፈልጋል';

  @override
  String get emailInvalid => 'ትክክለኛ የኢሜይል አድራሻ ያስገቡ';

  @override
  String get telemetry => 'ቴሌሜትሪ';

  @override
  String get refresh => 'አድስ';

  @override
  String get latestReadings => 'የቅርብ ጊዜ ንባቦች';

  @override
  String get samples => 'ናሙናዎች';

  @override
  String get trend => 'አዝማሚያ';

  @override
  String get needMoreSamples => 'አዝማሚያ ለመሳል ቢያንስ ሁለት ናሙናዎች ያስፈልጋሉ።';

  @override
  String get noTelemetryYet => 'ለዚህ መሣሪያ እስካሁን ቴሌሜትሪ አልተመዘገበም።';

  @override
  String get upgradeToPremium => 'ወደ Premium ይለውጡ';

  @override
  String get upgradeToFamily => 'ወደ Family ይለውጡ';

  @override
  String get b2cPremium => 'Premium';

  @override
  String get b2cFamily => 'Family';

  @override
  String get b2cFree => 'ነፃ';

  @override
  String get payViaTelebirr => 'በቴሌብር ይክፈሉ';

  @override
  String get acceptedPaymentMethods => 'የተቀበሉ: ቴሌብር፣ በቢር፣ ካርዶች';

  @override
  String get unlimitedDevices => 'ወሰን አልባ መሣሪያዎች';

  @override
  String get automationsAndScenes => 'ራስ-ሰር ተግባሮች + ስኪኖች';

  @override
  String get otaUpdates => 'OTA ዝመናዎች';

  @override
  String get energyMonitoring => 'የኃይል መከታተል';

  @override
  String get anomalyAlerts => 'የአደጋ ማንቂያዎች';

  @override
  String get fiveMembersShared => '5 አባላት + የጋራ ቤቶች';

  @override
  String get prioritySupport => 'ቅድሚያ ድጋፍ';

  @override
  String get energyMonitoringNotAvailable =>
      'የኃይል መከታተል በ SHE-R8 እና SHE-R16 ላይ ይገኛል። የእርስዎ SHE-R4 መሣሪያ የኃይል ሰንሰር የለውም።';

  @override
  String get todaySummary => 'የዛሬ ማጠቃለያ';

  @override
  String get sevenDayHistory => '7-ቀን ታሪክ';

  @override
  String get fourteenDayHistory => '14-ቀን ታሪክ';

  @override
  String get thirtyDayHistory => '30-ቀን ታሪክ';

  @override
  String get anomalyDetection => 'የአደጋ ማሳወቂያ';

  @override
  String get monthlyProjection => 'ወርሃዊ ግምት';

  @override
  String get atCurrentRate => 'በአሁኑ ደረጃ እያገኙ ነው';

  @override
  String get thisMonth => 'በዚህ ወር';

  @override
  String get powerSpikeDetected => 'የኃይል መጠን መጨመር';

  @override
  String get powerConsumptionHigh => 'የእርስዎ የኃይል መጠን ከመደበኛው 3 እጥፍ ጨምሯል';

  @override
  String get scenesRowTitle => 'ስኪኖች';

  @override
  String get goodMorning => 'እንደምን አደሩ';

  @override
  String get leavingHome => 'ከቤት መውጣት';

  @override
  String get movieNight => 'የፊልም ምሽት';

  @override
  String get sleepMode => 'የእንቅልፍ ሁነታ';

  @override
  String get voiceControl => 'የድምፅ ቁጥጥር';

  @override
  String get heySheba => 'ሰበኣ';

  @override
  String get voiceListening => 'በማዳመጥ ላይ...';

  @override
  String get voiceProcessing => 'በማስኬድ ላይ...';

  @override
  String get voiceLastIntent => 'የመጨረሻ ትዕዛዝ';

  @override
  String get voiceConfidence => 'እምነት';

  @override
  String get voiceNotAvailable => 'የድምፅ ቁጥጥር በ SHE-R16 ላይ ብቻ ይገኛል';

  @override
  String get selectTheme => 'ጭብጥ';

  @override
  String get darkMode => 'ጨለማ ሁነታ';

  @override
  String get lightMode => 'ብርሃን ሁነታ';

  @override
  String get systemTheme => 'ሲስተም';

  @override
  String get useEthiopianCalendar => 'የኢትዮጵያ ቀን መቁጠሪያ ይጠቀሙ';

  @override
  String get twoFactorAuth => 'ሁለት-ደረጃ ማረጋገጫ';

  @override
  String get mfaComingSoon => 'MFA ያንቁ (በ Phase 5B ይመጣል)';

  @override
  String get selectLanguage => 'ቋንቋ ይምረጡ';

  @override
  String get amharic => 'አማርኛ (Amharic)';

  @override
  String get english => 'English';

  @override
  String get retry => 'እንደገና ይሞክሩ';

  @override
  String get failedToLoadDevices => 'መሣሪያዎችን መጫን አልተሳካም';

  @override
  String get cannotDeleteOwnAccount => 'የራስዎን መለያ መሰረዝ አይችሉም';

  @override
  String get weakPassword =>
      'የይለፍ ቃል ቢያንስ 12 ቁጥር መሆን አለበት ከእነዚህ ጋር: 1 በዓቢይ፣ 1 በአነስተኛ፣ 1 ቁጥር፣ 1 ልዩ ቁምፊ';

  @override
  String get invalidEmail => 'ዋጋ በማይገባ ኢሜይል';

  @override
  String get invalidPhone => 'የኢትዮጵያ ስልክ ቅርጸት: +2519XXXXXXXX ወይም 09XXXXXXXX';

  @override
  String get donatedHaveAccount => 'መለያ አለዎት? ግባ';

  @override
  String get noAccountRegister => 'መለያ የለዎትም? ተመዝገብ';

  @override
  String get loading => 'በመጫን ላይ';

  @override
  String get skip => 'ዝለል';

  @override
  String get next => 'ቀጣይ';

  @override
  String get getStarted => 'ጀምር';

  @override
  String get haveAccount => 'መለያ አለኝ';

  @override
  String get welcomeBack => 'እንኳን ደህና መጡ';

  @override
  String get signInSubtitle => 'ቤትዎን ለመቆጣጠር ይግቡ';

  @override
  String get emailOrPhone => 'ኢሜይል ወይም ስልክ';

  @override
  String get emailHint => 'you@example.com';

  @override
  String get forgotPassword => 'የይለፍ ቃል ረሱ?';

  @override
  String get or => 'ወይም';

  @override
  String get google => 'Google';

  @override
  String get apple => 'Apple';

  @override
  String get noAccount => 'መለያ የለዎትም?';

  @override
  String get signingIn => 'በመግባት ላይ…';

  @override
  String get ob1Title => 'ቤትዎ በእጅዎ';

  @override
  String get ob1Body => 'መብራቶችን፣ ሶኬቶችን እና መሣሪያዎችን ከየትኛውም ቦታ ይቆጣጠሩ።';

  @override
  String get ob2Title => 'ለኢትዮጵያ ቤቶች የተሠራ';

  @override
  String get ob2Intro => 'ዘመናዊ የቤት ቁጥጥር ለማካሄድ የሚያስፈልግዎ ሁሉ።';

  @override
  String get ob3Title2 => 'ዝግጁ ሲሆኑ';

  @override
  String get ob3Body2 => 'የመጀመሪያውን SHE መሣሪያዎን በሁለት ደቂቃ ውስጥ ያዘጋጁ።';

  @override
  String get featRemote => 'ከርቀት ቁጥጥር';

  @override
  String get featRemoteBody => 'ማንኛውንም ነገር ከስልክዎ ያብሩ ወይም ያጥፉ';

  @override
  String get featEnergyM => 'የኃይል ክትትል';

  @override
  String get featEnergyMBody => 'እያንዳንዱ መሣሪያ በብር ምን ያስከፍልዎታል ይመልከቱ';

  @override
  String get featAuto => 'ራስ-ሰር ተግባራት';

  @override
  String get featAutoBody => 'መርሃግብሮች፣ ትዕይንቶች እና ቀስቅሴዎች';

  @override
  String get navHome => 'መነሻ';

  @override
  String get navDevices => 'መሣሪያዎች';

  @override
  String get navAutomations => 'ራስ-ሰር';

  @override
  String get navEnergy => 'ኃይል';

  @override
  String get navMore => 'ተጨማሪ';

  @override
  String get moreTitle => 'ተጨማሪ';

  @override
  String get settingsSubtitle => 'ቋንቋ፣ ሰርቨር፣ አካውንት';

  @override
  String get notifications => 'ማሳወቂያዎች';

  @override
  String get unread => 'ያልተነበቡ';

  @override
  String get markAllRead => 'ሁሉንም እንደተነበበ ምልክት አድርግ';

  @override
  String get noNotifications => 'እስካሁን ማሳወቂያ የለም';

  @override
  String get activate => 'አስጀምር';

  @override
  String get otaTitle => 'የሶፍትዌር ዝማኔ';

  @override
  String get otaSubtitle => 'የመሣሪያ ዝማኔዎችን ይፈትሹ እና ይጫኑ';

  @override
  String get otaDevices => 'መሣሪያዎች';

  @override
  String get otaUpdating => 'ሶፍትዌር በማዘመን ላይ';

  @override
  String otaRollingOut(String version) {
    return 'ስሪት $version በመሰራጨት ላይ ነው። መሣሪያዎቹን ኃይል ላይ ያቆዩዋቸው።';
  }

  @override
  String get otaUpToDate => 'ወቅታዊ ነው';

  @override
  String otaAllRunning(String version) {
    return 'ሁሉም መሣሪያዎች $version እየሠሩ ናቸው።';
  }

  @override
  String get otaNoneAvailable => 'ምንም የሶፍትዌር ዝማኔዎች የሉም።';

  @override
  String otaReadyToInstall(String version) {
    return 'ስሪት $version ለመጫን ዝግጁ ነው።';
  }

  @override
  String get otaRolloutIncomplete => 'ዝማኔው አልተጠናቀቀም።';

  @override
  String get otaAdminHint => 'አስተዳዳሪ ከአስተዳዳሪ ኮንሶል አዲስ ዝማኔ መጀመር ይችላል።';

  @override
  String get otaNoDevicesTitle => 'ምንም መሣሪያዎች የሉም';

  @override
  String get otaNoDevicesBody => 'መሣሪያዎች ለዚህ ቤት ሲዘግቡ እዚህ ይታያሉ።';

  @override
  String get otaDeviceFallback => 'መሣሪያ';

  @override
  String get otaUnknown => 'ያልታወቀ';

  @override
  String otaFirmware(String version) {
    return 'ሶፍትዌር $version';
  }

  @override
  String get otaAbort => 'ዝማኔውን አቁም';

  @override
  String otaInstall(String version) {
    return '$version ጫን';
  }

  @override
  String get otaStatusUpdated => 'ተዘምኗል';

  @override
  String get otaStatusUpdating => 'በማዘመን ላይ';

  @override
  String get otaStatusWaitingApproval => 'ፍቃድ በመጠበቅ ላይ';

  @override
  String get otaStatusApproved => 'ተፈቅዷል';

  @override
  String get otaStatusDeclined => 'ተቀባይነት አላገኘም';

  @override
  String get otaStatusFailed => 'አልተሳካም';

  @override
  String get otaStatusUpToDate => 'ወቅታዊ ነው';

  @override
  String get otaUpdateFailed => 'ዝማኔው አልተሳካም';

  @override
  String get otaUpdateAborted => 'ዝማኔው ተቋርጧል';

  @override
  String get gateTitle => 'የጋት ቁራጭ';

  @override
  String get gateSubtitle => 'ጋቱን ይክፈቱ፣ ይዝጉ ወይም ያረፉ';

  @override
  String get gateOpen => 'ክፈት';

  @override
  String get gateClose => 'ግፊት';

  @override
  String get gateStop => 'ማስቆሚያ';

  @override
  String get gateStatusOpen => 'ክፈት';

  @override
  String get gateStatusClosed => 'ዝግ';

  @override
  String get gateStatusStopped => 'ቆሟል';

  @override
  String get gateStatusIdle => 'የለም';

  @override
  String get gateStatusUnknown => 'ያልታወቀ';

  @override
  String get gateStatusOpening => 'በመክፈት ላይ…';

  @override
  String get gateStatusClosing => 'በመዝጋት ላይ…';

  @override
  String get gateStatusStopping => 'በመከለዕ ላይ…';

  @override
  String get gateCurrentState => 'የአሁኑ ሁኔታ';

  @override
  String get gateCommandQueued => 'ትእዛዝ ተልኳል';

  @override
  String gateOffline(Object name) {
    return '$name ከመስመር ውጪ ነው — ትእዛዝ አልተላከም።';
  }

  @override
  String gateCommandError(Object error) {
    return 'የጋት ትእዛዝ አልተሳካም: $error';
  }

  @override
  String get offlineTitle => 'ከመስመር ውጪ ነዎት';

  @override
  String get offlineBody => 'የተቀመጠ መረጃ ይታያል። በራስ-ሰር እንደገና እንገናኛለን።';

  @override
  String get offlineRetry => 'እንደገና ሞክር';

  @override
  String get offlineDismiss => 'ዝጋ';

  @override
  String get queuedTitle => 'በተራ የተቀመጡ ትእዛዞች';

  @override
  String get queuedSubtitle => 'እንደገና ሲገናኙ ለመላክ በመጠበቅ ላይ';

  @override
  String get queuedEmptyTitle => 'በተራ የተቀመጠ የለም';

  @override
  String get queuedEmptyBody => 'ከመስመር ውጪ ሲሆኑ የሚልኩት ትእዛዝ እዚህ ተጠብቆ በራስ-ሰር ይላካል።';

  @override
  String get queuedSendAll => 'ሁሉንም ላክ';

  @override
  String get queuedClear => 'አጽዳ';

  @override
  String get errorWidgetMessage =>
      'Something went wrong. Restart the app if this persists.';

  @override
  String get splashWordmark1 => 'ስማርት መኖር';

  @override
  String get splashWordmark2 => 'ኢትዮጵያ';

  @override
  String get mfaCodeInvalidApp =>
      'That code did not match. Check your authenticator app and try the next code.';

  @override
  String get invalidCredentials => 'Invalid email or password';

  @override
  String get mfaPromptBody =>
      'Enter the 6-digit code from your authenticator app, or a 10-character recovery code if you no longer have the app.';

  @override
  String get mfaCodeLabel => 'Code or recovery code';

  @override
  String get signIn => 'Sign In';

  @override
  String get resetPasswordTitle => 'Reset your password';

  @override
  String get resetEmailHint => 'The email you signed up with';

  @override
  String get resetLinkSent =>
      'If that email has an account, a reset link is on its way.';

  @override
  String get passwordChanged => 'Password changed — you can sign in now.';

  @override
  String get chooseNewPassword => 'Choose a new password';

  @override
  String get newPassword => 'New password';

  @override
  String get confirmPassword => 'Confirm password';

  @override
  String get passwordPolicyHint =>
      'At least 12 characters, with uppercase, lowercase, a number and a symbol.';

  @override
  String get pwRuleLength => 'Password must be at least 12 characters';

  @override
  String get pwRuleUppercase => 'Password must contain an uppercase letter';

  @override
  String get pwRuleLowercase => 'Password must contain a lowercase letter';

  @override
  String get pwRuleNumber => 'Password must contain a number';

  @override
  String get pwRuleSymbol => 'Password must contain a symbol';

  @override
  String get pwRuleMismatch => 'The two passwords do not match';

  @override
  String get setPassword => 'Set password';

  @override
  String get continueLabel => 'Continue';

  @override
  String get tooManyAttempts => 'Too many attempts. Try again later.';

  @override
  String get cannotReachServer => 'Cannot reach server. Check your connection.';

  @override
  String get loginFailed => 'Login failed. Please try again.';

  @override
  String socialCancelled(String provider) {
    return '$provider sign-in cancelled';
  }

  @override
  String socialNotAvailable(String provider) {
    return '$provider sign-in is not available on this server';
  }

  @override
  String socialFailed(String provider) {
    return '$provider sign-in failed. Please try again.';
  }

  @override
  String get welcomeHome => 'Welcome Home';

  @override
  String get emailAddressHint => 'Email address';

  @override
  String get passwordRequired => 'Password required';

  @override
  String get orContinueWith => 'or continue with';

  @override
  String get createAccount => 'Create account';

  @override
  String get footerBrand => 'Smart Home Ethiopia • SHE';

  @override
  String serverLabel(String url) {
    return 'Server: $url';
  }

  @override
  String get localControlNoInternet => 'Local control (no internet)';

  @override
  String get createAccountTitle => 'Create Account';

  @override
  String get joinShe => 'Join Smart Home Ethiopia';

  @override
  String get registerSubtitle =>
      'Create your account to start controlling your home';

  @override
  String get nameTooShort => 'Name is too short';

  @override
  String get phoneOptional => 'Phone (optional)';

  @override
  String get phoneHintFormat => '+2519XXXXXXXX or 09XXXXXXXX';

  @override
  String get passwordHelper =>
      'Min 12 chars: 1 upper, 1 lower, 1 digit, 1 special';

  @override
  String get emailAlreadyRegistered =>
      'Email already registered. Try logging in.';

  @override
  String get registrationFailed => 'Registration failed. Please try again.';

  @override
  String get alreadyHaveAccount => 'Already have an account? ';

  @override
  String get pwMinLength => 'Min 12 characters';

  @override
  String get pwUpper => 'Must contain 1 uppercase';

  @override
  String get pwLower => 'Must contain 1 lowercase';

  @override
  String get pwDigit => 'Must contain 1 digit';

  @override
  String get pwSpecial => 'Must contain 1 special char';

  @override
  String mfaStatusError(String error) {
    return 'Could not read 2FA status: $error';
  }

  @override
  String get mfaEnterCode =>
      'Enter the 6-digit code from your authenticator app';

  @override
  String get mfaCodeInvalidClock =>
      'That code did not match. Check your phone\'s clock, then try the next code.';

  @override
  String get mfaSetupExpired =>
      'Start the setup again — the setup key expired.';

  @override
  String get mfaAlreadyOn => 'Two-factor authentication is already on.';

  @override
  String get mfaNotOn => 'Two-factor authentication is not on.';

  @override
  String get passwordIncorrect => 'Password is incorrect.';

  @override
  String get serverError =>
      'Something went wrong on the server. Please try again — if it keeps failing, the backend log has the reason.';

  @override
  String get mfaTypePasswordFirst =>
      'Type your password first, then press Turn off.';

  @override
  String get mfaOffTitle => 'Add a second step when you sign in';

  @override
  String get mfaOffBody =>
      'You will be asked for a 6-digit code from an authenticator app (Google Authenticator, Authy, Aegis or 1Password) in addition to your password.';

  @override
  String get mfaSetUp => 'Set up two-factor authentication';

  @override
  String get mfaStep1 => '1. Add the secret to your authenticator app';

  @override
  String get mfaSetupKeyManual => 'Or type this setup key manually:';

  @override
  String get setupKeyCopied => 'Setup key copied';

  @override
  String get copySetupKey => 'Copy setup key';

  @override
  String get mfaStep2 => '2. Enter the 6-digit code it now shows';

  @override
  String get sixDigitCode => '6-digit code';

  @override
  String get verifyAndTurnOn => 'Verify and turn on';

  @override
  String get mfaIsOn => 'Two-factor authentication is ON';

  @override
  String get saveRecoveryCodes => 'Save these recovery codes now';

  @override
  String get recoveryCodesBody =>
      'They are the only way back in if you lose your phone. They will not be shown again.';

  @override
  String get turnOffMfa => 'Turn off two-factor authentication';

  @override
  String get mfaDisableWhy =>
      'Your password is required, so a stolen unlocked phone cannot quietly remove the second factor.';

  @override
  String get manageGroup => 'Manage group';

  @override
  String get edit => 'Edit';

  @override
  String get delete => 'Delete';

  @override
  String groupCreated(String name, int count) {
    return '$name created · $count device(s)';
  }

  @override
  String groupUpdated(String name) {
    return '$name updated';
  }

  @override
  String get deleteGroupTitle => 'Delete group?';

  @override
  String deleteGroupBody(String name) {
    return 'This removes \"$name\". Devices are not changed.';
  }

  @override
  String groupDeleted(String name) {
    return '$name deleted';
  }

  @override
  String get sceneDefaultName => 'ስኪን';

  @override
  String sceneActivated(String name, int count) {
    return '$name on · $count device(s) updated';
  }

  @override
  String scenePartlyApplied(
      String name, int ok, int failedCount, String failedList) {
    return '$name partly applied · $ok ok, $failedCount failed: $failedList';
  }

  @override
  String sceneActivateFailed(String name, String error) {
    return 'Could not activate $name: $error';
  }

  @override
  String get climate => 'Climate';

  @override
  String get sensors => 'Sensors';

  @override
  String get addisAbaba => 'Addis Ababa';

  @override
  String get serverTimeout =>
      'The server took too long to respond. Check that the backend is running and reachable.';

  @override
  String get serverUnreachable =>
      'Could not reach the server. Check your Wi-Fi and that the backend is running.';

  @override
  String serverReturned(String status) {
    return 'Server returned $status.';
  }

  @override
  String deviceOfflineNotSent(String name) {
    return '$name is offline — the command was not sent.';
  }

  @override
  String get onLabel => 'On';

  @override
  String get offLabel => 'Off';

  @override
  String get boardUnreachable => 'board unreachable';

  @override
  String queuedLocalControlFailed(String reason) {
    return 'Queued — local control failed: $reason';
  }

  @override
  String couldNotReachDevice(String name, String error) {
    return 'Could not reach $name: $error';
  }

  @override
  String get renameDevice => 'Rename device';

  @override
  String get nameLabel => 'Name';

  @override
  String technicalName(String name) {
    return 'Technical name: $name';
  }

  @override
  String get nameCleared => 'Name cleared';

  @override
  String renamedTo(String name) {
    return 'Renamed to \"$name\"';
  }

  @override
  String couldNotRename(String error) {
    return 'Could not rename: $error';
  }

  @override
  String get parentDevices => 'Parent devices';

  @override
  String get noHomeLoaded => 'No home loaded yet';

  @override
  String get noHomeLoadedBody =>
      'Open the dashboard once, then come back here.';

  @override
  String get goToDashboard => 'Go to dashboard';

  @override
  String get failedToLoadDevice => 'Failed to load device';

  @override
  String errorLabel(String error) {
    return 'Error: $error';
  }

  @override
  String get noDevicesInBoard => 'No devices in this board.';

  @override
  String failedToSwitch(String name) {
    return 'Failed to switch $name';
  }

  @override
  String get displayName => 'Display name';

  @override
  String get leaveEmptyDefault => 'Leave empty to use the default name';

  @override
  String couldNotUploadImage(String error) {
    return 'Could not upload that image: $error';
  }

  @override
  String get enterGroupName => 'Enter a group name';

  @override
  String get groupName => 'Group name';

  @override
  String get iconLabel => 'Icon';

  @override
  String get coverImage => 'Cover image';

  @override
  String devicesSelected(int count) {
    return 'Devices ($count selected)';
  }

  @override
  String get noDevicesFoundHome => 'No devices found for this home.';

  @override
  String get tickRelaysHint => 'Tick the relays you want in this group.';

  @override
  String get create => 'Create';

  @override
  String groupTurned(String name, String state) {
    return '$name turned $state';
  }

  @override
  String get onWord => 'on';

  @override
  String get offWord => 'off';

  @override
  String failedWith(String error) {
    return 'Failed: $error';
  }

  @override
  String get deleteSceneTitle => 'Delete scene?';

  @override
  String deleteSceneBody(String name) {
    return 'This removes \"$name\". Devices are not changed.';
  }

  @override
  String get details => 'Details';

  @override
  String get createScene => 'Create Scene';

  @override
  String get newScene => 'New scene';

  @override
  String get editScene => 'Edit scene';

  @override
  String get sceneName => 'Scene name';

  @override
  String get removeImage => 'Remove image';

  @override
  String couldNotLoadDevices(String error) {
    return 'Could not load devices: $error';
  }

  @override
  String couldNotLoadScenes(String error) {
    return 'Could not load scenes: $error';
  }

  @override
  String get pleaseNameScene => 'Please give the scene a name';

  @override
  String sceneActivatedCount(String name, int count) {
    return '$name activated · $count device(s)';
  }

  @override
  String sceneResultCounts(int ok, int failed) {
    return '$ok ok · $failed failed';
  }

  @override
  String get failedToLoadEnergy => 'Failed to load energy data';

  @override
  String get pzemSensorHint =>
      'Make sure your device has a PZEM-004T sensor (SHE-R8/R16).';

  @override
  String energyHistoryDays(int days) {
    return 'Energy History ($days days)';
  }

  @override
  String get anomalySubtitle =>
      'Alerts when consumption is 3x above 7-day baseline';

  @override
  String atCurrentRateKwh(String kwh) {
    return 'At current rate, ~$kwh kWh this month';
  }

  @override
  String couldNotLoadGroup(String error) {
    return 'Could not load the group: $error';
  }

  @override
  String get groupNoLongerExists => 'This group no longer exists.';
}
