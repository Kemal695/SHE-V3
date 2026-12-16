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
  String get rememberMe => 'አስታውሰኝ';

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

  @override
  String get about => 'About';

  @override
  String get account => 'Account';

  @override
  String get accountDetailsManaged =>
      'Account details are managed by your home administrator and cannot ';

  @override
  String get activateScene => 'Activate scene';

  @override
  String get add => 'Add';

  @override
  String get addAnotherDevice => 'Add another device';

  @override
  String get addAtLeastOneAction => 'Add at least one action.';

  @override
  String get alerts => 'Alerts';

  @override
  String get alertsSubtitle => 'Offline, firmware & health notices';

  @override
  String get apiBaseUrl => 'API base URL';

  @override
  String get apiBaseUrlHint => 'http://<server-ip>:8080';

  @override
  String get arriveHome => 'Arrive home';

  @override
  String get arriveOrLeave => 'Arrive or leave?';

  @override
  String atEventEveryDay(String event) {
    return 'At $event, every day';
  }

  @override
  String atTime(String time) {
    return 'At $time';
  }

  @override
  String atTimeDay(String time, String day) {
    return 'At $time, $day';
  }

  @override
  String get autoFollowLanguage => 'Auto (follow app language)';

  @override
  String get automationLabel => 'Automation';

  @override
  String get automationName => 'Automation name';

  @override
  String automationWillStop(String name) {
    return '\"$name\" will stop running.';
  }

  @override
  String get availableLater => 'Available in a later release';

  @override
  String get avatarColour => 'Avatar colour';

  @override
  String get back => 'Back';

  @override
  String get boardDidNotConfirm => 'Board did not confirm.';

  @override
  String get boardIp => 'Board IP';

  @override
  String get boardIpHelper =>
      'Only needed if the board is not auto-discovered (mDNS). Usually leave blank.';

  @override
  String get boardIpHelperShort =>
      'Only if the board is not discovered automatically.';

  @override
  String get boardIpHint => '192.168.1.50';

  @override
  String get boardIpOptional => 'Board IP (optional)';

  @override
  String get boardNotReachable => 'Board not reachable';

  @override
  String boardRefusedScene(String error) {
    return 'Board refused the scene: $error';
  }

  @override
  String boardRefusedSchedule(String error) {
    return 'Board refused the schedule: $error';
  }

  @override
  String get boardReportsOff =>
      'The board reports OFF — no load detected on this circuit.';

  @override
  String get boardSettings => 'Board settings';

  @override
  String get businessPlans => 'Business plans';

  @override
  String get businessPlansBody =>
      'Business tiers are quoted per property. Contact the SHE team and we ';

  @override
  String get cannotReachCloud => 'Cannot reach SHE cloud';

  @override
  String get changePassword => 'Change password';

  @override
  String get changePin => 'Change PIN';

  @override
  String get channelsInScene => 'Channels in the scene (leave off to skip):';

  @override
  String chapaSays(String status) {
    return 'Chapa says: $status';
  }

  @override
  String get chooseAPlan => 'Choose a Plan';

  @override
  String get planDetailsInPlans => 'ሙሉ የእቅድ ዝርዝሩን በእቅዶች ስር ይመልከቱ';

  @override
  String get billedMonthly => 'በወር ይከፈላል';

  @override
  String get billedAnnually => 'በዓመት አንድ ጊዜ ይከፈላል';

  @override
  String get currentPlan => 'የአሁኑ እቅድ';

  @override
  String get chooseFromGallery => 'Choose from gallery';

  @override
  String get chooseWatchDevice => 'Choose the device this automation watches.';

  @override
  String get close => 'Close';

  @override
  String get confirmItsYou => 'Confirm it is you';

  @override
  String get confirmNewPassword => 'Confirm new password';

  @override
  String get connect => 'Connect';

  @override
  String get contactSales => 'Contact Sales';

  @override
  String get continuousHeyRobi => 'Continuous \"Hey Robi\"';

  @override
  String get control => 'Control';

  @override
  String get createAutomation => 'Create Automation';

  @override
  String get automationSummary => 'Summary';

  @override
  String get summaryPlaceholder =>
      'Choose when it starts and what it should do.';

  @override
  String get cronLabel => 'Cron (min hour day month weekday)';

  @override
  String get cronNeedsFiveFields =>
      'Cron needs 5 fields — minute hour day-of-month month day-of-week, ';

  @override
  String get cronNeedsFiveFieldsShort => 'Needs 5 fields, e.g. \"0 6 * * *\"';

  @override
  String get crossesHomeFence => 'Runs when your phone crosses the home fence.';

  @override
  String get currentPassword => 'Current password';

  @override
  String get customCron => 'Custom cron';

  @override
  String get deleteAutomationBody => 'Deleting a rule does not change devices.';

  @override
  String get deleteAutomationTitle => 'Delete automation?';

  @override
  String get devices => 'Devices';

  @override
  String get devicesCouldNotLoad =>
      'Devices could not be loaded — tap Retry above.';

  @override
  String get devicesLoadFailedBody =>
      'Could not load your devices, so nothing can be picked yet. ';

  @override
  String get disable => 'Disable';

  @override
  String get disabled => 'Disabled';

  @override
  String distanceLabel(int meters) {
    return 'Distance: $meters m';
  }

  @override
  String get doNothing => 'Do nothing';

  @override
  String get doThis => 'Do this';

  @override
  String get duplicate => 'Duplicate';

  @override
  String get duplicated => 'Duplicated.';

  @override
  String get editAutomation => 'Edit automation';

  @override
  String get enable => 'Enable';

  @override
  String get enableRobi => 'Enable Robi?';

  @override
  String get enabled => 'Enabled';

  @override
  String get enterCurrentPassword => 'Enter your current password';

  @override
  String get enterPasswordResetPin =>
      'Enter your account password to reset the PIN. A wrong password ';

  @override
  String get everyActionNeedsDevice =>
      'Every action needs a device — tap it to choose one.';

  @override
  String get everyDay => 'Every day';

  @override
  String get everyDayLower => 'every day';

  @override
  String get exampleCommands => 'Example Commands';

  @override
  String get firmware => 'Firmware';

  @override
  String get firmwareSubtitle => 'OTA rollouts & board updates';

  @override
  String get forgotPinReset => 'Forgot PIN? Reset';

  @override
  String get freePlanUpgrade => 'Free plan — upgrade to Premium';

  @override
  String get groupLabel => 'Group';

  @override
  String get hiddenNotShown => 'Hidden (not shown in the list)';

  @override
  String get hideFromList => 'Hide from list';

  @override
  String get homeLocationSaved => 'Home location saved';

  @override
  String get hour => 'Hour';

  @override
  String get httpsOnly => 'This build only accepts https:// and wss:// URLs';

  @override
  String get included => 'Included';

  @override
  String get initiatingPayment => 'Initiating payment...';

  @override
  String get ivePaidCheck => 'I\'ve paid — check my subscription';

  @override
  String lastRun(String value) {
    return 'Last run: $value';
  }

  @override
  String get leaveHome => 'Leave home';

  @override
  String get loadingDevices => 'Loading your devices…';

  @override
  String get loadingProfile => 'Loading your profile...';

  @override
  String get localAdminIntro =>
      'These let the app reach your backend and control ';

  @override
  String get localAdminSaved => 'Local admin settings saved';

  @override
  String get localAdminSubtitle => 'Server & local Wi-Fi control';

  @override
  String get localAdminTitle => 'Local admin';

  @override
  String get localControl => 'Local control';

  @override
  String get localControlSection => 'Local control (offline Wi-Fi)';

  @override
  String get localControlSubtitle => 'Control the board directly over Wi-Fi';

  @override
  String get localPopDigits => 'Local control PoP (9 digits)';

  @override
  String get localPopLabel => 'Local control PoP (9-digit)';

  @override
  String get location => 'Location';

  @override
  String get locationPermissionRequired => 'Location permission is required';

  @override
  String get lockCommand => 'Lock command';

  @override
  String get lockedConfirm => 'Locked (confirm before running)';

  @override
  String get lockedLabel => 'Locked';

  @override
  String get manualNothingHint =>
      'A manual automation has nothing to configure — it only runs when ';

  @override
  String get matchesWord => 'matches';

  @override
  String get memberSince => 'Member since';

  @override
  String get membersMoreSubtitle => 'People with access to this home';

  @override
  String get mfaSubtitle => 'Add a 6-digit code when you sign in';

  @override
  String get minute => 'Minute';

  @override
  String get myCommands => 'My commands';

  @override
  String get neverRunYet => 'Never run yet';

  @override
  String get newAutomation => 'New automation';

  @override
  String get newBoardScene => 'New board scene';

  @override
  String get newBoardSchedule => 'New board schedule';

  @override
  String get noActions => 'No actions';

  @override
  String get noAutomationsHint =>
      'Create one and it runs on its own — no taps needed.';

  @override
  String get noAutomationsYet => 'No automations yet';

  @override
  String get noDaysOneShot => 'No days selected = one-shot (fires once).';

  @override
  String get noPlansAvailable => 'No plans are available right now';

  @override
  String get notSetOnAccount => 'Not set on this account';

  @override
  String get nothingToSetUp => 'Nothing to set up';

  @override
  String get onASchedule => 'On a schedule';

  @override
  String get onWeekdays => 'on weekdays';

  @override
  String get onWeekends => 'on weekends';

  @override
  String get onlyOnOffSupported => 'Only turn on / off is supported yet';

  @override
  String get organisation => 'Organisation';

  @override
  String get paramLabel => 'Param';

  @override
  String get parentDevicesSubtitle => 'Every board provisioned in this home';

  @override
  String get passwordChangedSnack => 'Password changed';

  @override
  String get paymentConfirmed => 'Payment confirmed — your plan is active';

  @override
  String get phoneNumber => 'Phone number';

  @override
  String get pickTimeItRuns => 'Pick the time it runs';

  @override
  String get pinLabel => 'PIN';

  @override
  String get plan => 'Plan';

  @override
  String get pleaseNameAutomation => 'Please give the automation a name';

  @override
  String get popHelper =>
      'On the device label. Lets the app control devices over Wi-Fi when the internet is down.';

  @override
  String get popHint => '123456789';

  @override
  String get positionPhoto => 'Position photo';

  @override
  String get preferences => 'Preferences';

  @override
  String get preferredLanguage => 'Preferred language';

  @override
  String get profile => 'Profile';

  @override
  String get profileMoreSubtitle => 'Your account, password & details';

  @override
  String get profileSubtitle => 'View and edit your account info';

  @override
  String get recentRuns => 'Recent runs';

  @override
  String get removePhoto => 'Remove photo';

  @override
  String get repeat => 'Repeat';

  @override
  String get reset => 'Reset';

  @override
  String get resetToDefaults => 'Reset to defaults';

  @override
  String get resetToDefaultsMsg => 'Reset to build defaults';

  @override
  String get robi => 'Robi';

  @override
  String get robiContinuousBody =>
      'Robi will listen continuously for \"Hey Robi\". Audio is analysed ';

  @override
  String get robiContinuousFailed =>
      'Could not start continuous listening — microphone ';

  @override
  String robiDownloading(String percent) {
    return 'Downloading speech model… $percent%';
  }

  @override
  String get robiExperimentalMic =>
      'Experimental: takes the mic and breaks voice commands';

  @override
  String get robiHoldingMic =>
      'Holding the microphone — in-app voice is blocked';

  @override
  String get robiListening => 'Robi is listening for \"Hey Robi\".';

  @override
  String get robiNotificationBody =>
      'Robi will show a notification you can tap to open the microphone ';

  @override
  String get robiPermissionsRequired =>
      'Microphone and notification permissions are required for the ';

  @override
  String get robiReady =>
      'Robi is ready. Tap the Robi notification to speak, or turn on ';

  @override
  String get robiSubtitleArmed => 'Tap the Robi notification to speak';

  @override
  String get robiSubtitleListening =>
      'Listening for \"Hey Robi\" — in-app voice is blocked while this is on';

  @override
  String get robiSubtitleOff => 'Add a notification you can tap to speak';

  @override
  String get runNow => 'Run now';

  @override
  String get runningLabel => 'Running…';

  @override
  String get runsWhileOpen =>
      'Runs while the app is open. Stand at home when you set this.';

  @override
  String get savingLabel => 'Saving…';

  @override
  String get sayAnotherCommand => 'Say another command';

  @override
  String get sayHint => 'e.g. goodnight';

  @override
  String get sayLabel => 'Say';

  @override
  String get sceneLabel => 'Scene';

  @override
  String get sceneNameExample => 'Name (e.g. Load shed, Movie)';

  @override
  String get scenes => 'Scenes';

  @override
  String get schedules => 'Schedules';

  @override
  String get scopeLabel => 'Scope';

  @override
  String get security => 'Security';

  @override
  String get selectDevice => 'Select device';

  @override
  String get selectTime => 'Select time';

  @override
  String get server => 'Server';

  @override
  String get serverEndpoints => 'Server endpoints';

  @override
  String get serverEndpointsHint =>
      'Change these when the backend moves to a new address, ';

  @override
  String get setBrightness => 'Set brightness';

  @override
  String get setColor => 'Set color';

  @override
  String get setConditionHint =>
      'Set the condition that triggers this automation.';

  @override
  String get setDistanceHint =>
      'Set the distance and capture the home point on the previous step. ';

  @override
  String get setHomeLocation => 'Set home location to my current position';

  @override
  String get setPin => 'Set PIN';

  @override
  String get showHidden => 'Show hidden';

  @override
  String get showInList => 'Show in list';

  @override
  String get soon => 'Soon';

  @override
  String get startingLabel => 'Starting…';

  @override
  String get stepperDetails => 'Details';

  @override
  String get stepperThen => 'Then';

  @override
  String get stepperWhen => 'When';

  @override
  String get stopListening => 'Stop listening';

  @override
  String get subscription => 'Subscription';

  @override
  String get subscriptionSubtitle => 'Plan, billing & Premium';

  @override
  String get sunrise => 'Sunrise';

  @override
  String get sunriseOrSunset => 'Sunrise or sunset';

  @override
  String get sunriseOrSunsetQuestion => 'Sunrise or sunset?';

  @override
  String get sunset => 'Sunset';

  @override
  String get takePhoto => 'Take photo';

  @override
  String get telemetryBoardsSubtitle =>
      'Sensor & energy history for your boards';

  @override
  String get telemetryPickSubtitle => 'Pick a device to view its history';

  @override
  String get tenant => 'Tenant';

  @override
  String get tenantStatus => 'Tenant status';

  @override
  String get theme => 'Theme';

  @override
  String get thenCaps => 'THEN';

  @override
  String get thenSwitch => 'Then switch';

  @override
  String get triggerDeviceChange => 'When a device changes';

  @override
  String get triggerDeviceChangeSubtitle =>
      'e.g. lights turn on, motion detected';

  @override
  String get triggerLocationSubtitle => 'When you arrive or leave home';

  @override
  String get triggerManual => 'Manual (tap to run)';

  @override
  String get triggerManualSubtitle => 'Only runs when you press Run now';

  @override
  String get triggerSpecificTime => 'At a specific time';

  @override
  String get triggerSunrise => 'At sunrise or sunset';

  @override
  String get triggerSunriseSubtitle => 'Runs at a fixed sunrise/sunset time';

  @override
  String get triggerTimeSubtitle => 'Choose a time and repeat';

  @override
  String get triggerWhenI => 'Trigger when I…';

  @override
  String get turnOff => 'Turn OFF';

  @override
  String get turnOn => 'Turn ON';

  @override
  String get turnOnOffSwitch => 'Turn ON (off = switch off)';

  @override
  String get unknownError => 'unknown error';

  @override
  String get unlock => 'Unlock';

  @override
  String get unlockCommand => 'Unlock command';

  @override
  String get update => 'Update';

  @override
  String get updatePasswordSubtitle => 'Update the password used to sign in';

  @override
  String upgradeTo(String plan) {
    return 'Upgrade to $plan';
  }

  @override
  String get urlsNeedScheme =>
      'Both URLs must include a scheme (http:// or ws://)';

  @override
  String get userId => 'User ID';

  @override
  String get username => 'Username';

  @override
  String get verifyingLabel => 'Verifying…';

  @override
  String get versionSubtitle => 'SHE V3 — 3.0.0';

  @override
  String get voiceAndRobi => 'Voice & Robi';

  @override
  String get voiceCommands => 'Voice commands';

  @override
  String get voiceLanguage => 'Voice language';

  @override
  String get weekdays => 'Weekdays';

  @override
  String get weekdaysMonFri => 'Weekdays (Mon–Fri)';

  @override
  String get weekends => 'Weekends';

  @override
  String get weekendsSatSun => 'Weekends (Sat–Sun)';

  @override
  String get whatTime => 'What time?';

  @override
  String get whenCaps => 'WHEN';

  @override
  String whenParamValue(
      String name, String param, String comparator, String value) {
    return 'When $name.$param $comparator $value';
  }

  @override
  String get whenWord => 'When';

  @override
  String get whenYouTapRunNow => 'When you tap Run now';

  @override
  String get whichDevice => 'Which device?';

  @override
  String get wizardStepThen => 'What should happen?';

  @override
  String get wizardStepWhen => 'When does this automation start?';

  @override
  String get wsBaseUrl => 'WebSocket base URL';

  @override
  String get wsBaseUrlHint => 'ws://<server-ip>:8080';

  @override
  String get yourRole => 'Your role';

  @override
  String choosePlan(String plan) {
    return 'Choose $plan';
  }

  @override
  String couldNotSave(String error) {
    return 'Could not save: $error';
  }

  @override
  String couldNotSetHomeLocation(String error) {
    return 'Could not set home location: $error';
  }

  @override
  String couldNotVerify(String error) {
    return 'Could not verify: $error';
  }

  @override
  String devicesUnavailable(String error) {
    return 'Devices unavailable: $error';
  }

  @override
  String robiSubtitleError(String error) {
    return 'Not listening: $error';
  }

  @override
  String whenDeviceTurns(String name, String state) {
    return 'When $name turns $state';
  }

  @override
  String get aDevice => 'a device';

  @override
  String get ccDisableAutomation => 'Disable an automation';

  @override
  String get ccEnableAutomation => 'Enable an automation';

  @override
  String get ccRunAutomation => 'Run an automation';

  @override
  String get ccRunScene => 'Run a scene';

  @override
  String get ccTurnAllOff => 'Turn OFF all';

  @override
  String get ccTurnAllOn => 'Turn ON all';

  @override
  String get ccTurnOffDevice => 'Turn OFF a device';

  @override
  String get ccTurnOffGroup => 'Turn OFF a group';

  @override
  String get ccTurnOnDevice => 'Turn ON a device';

  @override
  String get ccTurnOnGroup => 'Turn ON a group';

  @override
  String get everything => 'Everything';

  @override
  String get lights => 'Lights';

  @override
  String get ok => 'OK';

  @override
  String get scheduleLabel => 'Schedule';

  @override
  String get sockets => 'Sockets';

  @override
  String turnDevice(String name, String state) {
    return 'turn $name $state';
  }

  @override
  String get verifyReset => 'Verify & reset';

  @override
  String get version => 'Version';

  @override
  String whenDeviceChanges(String name) {
    return 'When $name changes';
  }

  @override
  String get whenYouTapRun => 'When you tap Run';

  @override
  String deviceColon(String name) {
    return 'Device: $name';
  }

  @override
  String addingDeviceName(String name) {
    return 'Adding $name';
  }

  @override
  String networkColon(String ssid) {
    return 'Network: $ssid';
  }

  @override
  String sendingWifiDetails(String ssid, String elapsed, String total) {
    return 'Sending Wi-Fi details to \"$ssid\"… ${elapsed}s / ${total}s';
  }

  @override
  String bluetoothErrorCode(String code) {
    return 'Bluetooth error $code';
  }

  @override
  String noAnswerBle(String device, String seconds) {
    return 'No answer from $device over Bluetooth (${seconds}s). Check that the device is powered on and not still connected to another phone, then scan again.';
  }

  @override
  String couldNotConnectBle(String device) {
    return 'Could not connect to $device. Make sure it is powered on, nearby, and not already connected to another phone.';
  }

  @override
  String macSuffixMismatch(String suffix, String device, String advertised) {
    return 'This MAC ends in $suffix but $device advertises …$advertised. Check the label — adding the wrong MAC binds a different device to your home.';
  }

  @override
  String serverUnhealthy(String url, String code) {
    return 'The server at $url is not healthy (HTTP $code).\n\nThe device would be told to use an address that is not working, so it would join your Wi-Fi and then never appear.';
  }

  @override
  String phoneCannotReachServer(String url) {
    return 'This phone cannot reach $url.\n\nThe device is about to be told where the server lives. If that address is wrong it will join your Wi-Fi and then never appear, with no way to recover except re-provisioning.\n\nCheck Settings → Server, and that this phone is on the same network as the server.';
  }

  @override
  String nodeAddedNotCheckedIn(String node, String home) {
    return '$node was added to your account, but it has not checked in yet.\n\nCheck the Wi-Fi password and try again. If it still does not appear, make sure the device belongs to \"$home\".';
  }

  @override
  String lookingForNode(String attempt, String total) {
    return 'Looking for the node in your home… ($attempt/$total)';
  }

  @override
  String waitingForDevice(String attempt, String total) {
    return 'Waiting for the device to report in… ($attempt/$total)';
  }

  @override
  String devicesFoundCount(String count) {
    return '$count device(s) found — tap one to continue';
  }

  @override
  String noDevicesLocationOff(String prefix) {
    return 'No devices found, and Location is switched off.\n\nAndroid can hide Bluetooth scan results while Location is off — on Android 11 and older it always does. Turn Location on and scan again.\n\nIf Location is already on, check that the board is powered and that its name starts with \"$prefix\".';
  }

  @override
  String scanFailedBluetooth(String error) {
    return 'Scan failed. Check that Bluetooth is on and the Nearby devices permission is granted.\n\n$error';
  }

  @override
  String advertisesSuffixHelper(String suffix) {
    return 'This device advertises …$suffix — type the full MAC from the label (the first 3 bytes are the manufacturer prefix and are not broadcast)';
  }

  @override
  String get provStepSendCreds => 'Sending Wi-Fi credentials';

  @override
  String get provStepConfirmWifi => 'Confirming Wi-Fi connection';

  @override
  String get provStepConfigureNode => 'Configuring node association';

  @override
  String get provStepConfirmNode => 'Confirming node association';

  @override
  String get provStepSetupNode => 'Setting up the node';

  @override
  String get preparingBluetooth => 'Preparing Bluetooth…';

  @override
  String get preparingCamera => 'Preparing the camera…';

  @override
  String get scanningDevices => 'Scanning devices…';

  @override
  String get noDevicesFound => 'No devices found.';

  @override
  String get deviceNamePrefix => 'Device name prefix';

  @override
  String get stopWaitingAndContinue => 'Stop waiting and continue';

  @override
  String get continueToDashboard => 'Continue to dashboard';

  @override
  String get openAndroidSettings => 'Open Android settings';

  @override
  String get deviceAddedSuccessfully => 'Device Added Successfully!!';

  @override
  String get openingDashboard => 'Opening dashboard…';

  @override
  String get scanQrCodeShort => 'Scan QR code';

  @override
  String get qrOrBluetooth =>
      'The QR on the device label adds it in one step. Otherwise pair over Bluetooth:';

  @override
  String get changePrefix => 'Change prefix';

  @override
  String get scanningDots => 'Scanning…';

  @override
  String get scanButton => 'Scan';

  @override
  String get popIntro =>
      'Enter the proof of possession (PoP) for this device. It is the 9-digit code printed on the device label or QR code.';

  @override
  String get proofOfPossession => 'Proof of possession';

  @override
  String get macNextHint =>
      'Next you will be asked for the device MAC address. Have the label handy, or scan the QR code instead.';

  @override
  String get scanQrInstead => 'Scan QR code instead';

  @override
  String get macFromQrHelper => 'Read from the QR code on the device label.';

  @override
  String get enterDifferentMac => 'Enter a different MAC';

  @override
  String get typeFullMac =>
      'Type the full 12-digit MAC printed on the device label';

  @override
  String get needsAll12Hex => 'Needs all 12 hex digits';

  @override
  String get noQrMacNote =>
      'No QR code was scanned, so SHE cannot read the address off the device — this is the only way to bind the right board to your home.';

  @override
  String get modelLabel => 'Model';

  @override
  String get homeNameFallback => 'Home';

  @override
  String get homeHelper =>
      'Add the device to the home it was factory-registered to — the backend addresses it by home, so a mismatch means commands never reach it.';

  @override
  String get networkNameSsid => 'Network name (SSID)';

  @override
  String get ssidTapHint => 'Tap a network below, or type a hidden one';

  @override
  String get refreshNetworks => 'Refresh the network list';

  @override
  String get noNetworksYet =>
      'No networks found. If yours is hidden, type its name above — otherwise tap refresh.';

  @override
  String get couldNotRefreshNetworks =>
      'Could not refresh the list. Tap the button to try again.';

  @override
  String get noNetworksFoundYet =>
      'No networks found yet — try again in a moment.';

  @override
  String get provisionButton => 'Provision';

  @override
  String get unnamedNetwork => '(unnamed)';

  @override
  String get openingCamera => 'Opening the camera…';

  @override
  String get cameraPermissionNeeded =>
      'SHE needs the camera permission to read the QR code on the device label. Allow the camera for this app in Android Settings, then try again.';

  @override
  String get qrNoPop =>
      'That QR code has no proof of possession — enter the 9-digit code printed on the label.';

  @override
  String get qrNoName =>
      'That QR code has no device name. Scan for Bluetooth devices below and pick yours — the proof of possession you scanned has been filled in.';

  @override
  String get qrNotProvCode =>
      'That QR code is not a device provisioning code. Scan the sticker on the device enclosure.';

  @override
  String get popMustBe9Digits =>
      'PoP must be the 9-digit code printed on the device label or QR.';

  @override
  String get verifyingPop => 'Verifying proof of possession…';

  @override
  String get incorrectPop =>
      'Incorrect proof of possession. Check the 9-digit code on the device label and try again.';

  @override
  String get fullMacNeeded =>
      'Enter the full 12-digit MAC (AA:BB:CC:DD:EE:FF) from the device label. The last 3 bytes alone are not enough.';

  @override
  String get selectWifiHint =>
      'Select a Wi-Fi network, or type the name of your hidden network.';

  @override
  String get checkingServer => 'Checking the server address…';

  @override
  String get couldNotAddDevice =>
      'Could not add the device to your account. Please try again.';

  @override
  String get somethingWentWrong =>
      'Something went wrong while adding the device. Please try again.';

  @override
  String get proofOfPossessionTitle => 'Proof of Possession';

  @override
  String get deviceDetailsTitle => 'Device Details';

  @override
  String get addingDeviceTitle => 'Adding Device';

  @override
  String get theSelectedHome => 'the selected home';

  @override
  String get tryAgain => 'Try again';

  @override
  String get scanDeviceQr => 'Scan device QR';

  @override
  String get popHint9 => '123456789';

  @override
  String get macHintExample => 'AA:BB:CC:DD:EE:FF';

  @override
  String get passwordDots => '••••••••';

  @override
  String get energyTodayAggregated => 'Today · aggregated across boards';

  @override
  String get energyToday => 'Energy today';

  @override
  String get thisWeek => 'This week';

  @override
  String get boardsCount => 'Boards';

  @override
  String get noBoardReadingsYet =>
      'No per-board readings yet. Tap a board to see its own energy history.';

  @override
  String get last7Days => 'Last 7 days';

  @override
  String get perBoard => 'Per board';

  @override
  String get noBoardsYet => 'No boards yet.';

  @override
  String get energyUnavailable => 'Energy unavailable';

  @override
  String get energyLoading => 'Loading…';

  @override
  String get energyPhase4Live => 'Live metrics available — Phase 4';

  @override
  String get energyPhase4Soon => 'Phase 4 — per-home aggregation coming soon';

  @override
  String get filterSystem => 'System';

  @override
  String get filterDevices => 'Devices';

  @override
  String get filterSecurity => 'Security';

  @override
  String get nothingInFilter => 'Nothing in this filter';

  @override
  String get notificationsHintAll =>
      'Device, energy and security alerts will appear here.';

  @override
  String get notificationsHintFiltered => 'Try a different category.';

  @override
  String get allLabel => 'All';

  @override
  String get prefixHint => 'SHE-';

  @override
  String get gotIt => 'Got it';

  @override
  String availableOnPlan(String plan) {
    return 'Available on the $plan plan.';
  }

  @override
  String get boardScenes => 'Board scenes';

  @override
  String boardScenesCount(String count) {
    return '$count · one tap, no internet needed';
  }

  @override
  String get noBoardScenes => 'No board scenes';

  @override
  String get noBoardScenesBody =>
      'A board scene stores channel states on the board itself and applies them with one tap — internet or not.';

  @override
  String get boardSchedules => 'Board schedules';

  @override
  String boardSchedulesCount(String count) {
    return '$count · run on the board, no internet needed';
  }

  @override
  String get noBoardSchedules => 'No board schedules';

  @override
  String get noBoardSchedulesBody =>
      'Schedules you add here are stored on the board itself and keep running through internet outages.';

  @override
  String get holdToSpeakSemantics => 'Voice control — hold to speak';

  @override
  String get heard => 'Heard';

  @override
  String get trySaying => 'Try saying';

  @override
  String get trySayingBody =>
      'turn on socket 1 · turn off light 2 · switch on socket 1 · turn on the living room';

  @override
  String get amharicNotSupported => 'Amharic may not be supported';

  @override
  String get amharicNotSupportedBody =>
      'This phone does not list an Amharic recognizer. Robi will still try; if nothing is understood, install an Amharic speech pack or switch the app to English.';

  @override
  String get howThisWorks => 'How this works';

  @override
  String get howThisWorksBody =>
      'Recognition runs on this phone, then the command goes to your board over the same API the app uses. So it works on every model — including the R24, which has no microphone.';

  @override
  String get allOn => 'All on';

  @override
  String get allOff => 'All off';

  @override
  String get devicesInGroup => 'Devices in this group';

  @override
  String get serverUpdated => 'Server updated';

  @override
  String get brightnessLabel => 'Brightness';

  @override
  String get speedLabel => 'Speed';

  @override
  String get onBadge => 'On';

  @override
  String get offBadge => 'Off';

  @override
  String get myDevices => 'My Devices';

  @override
  String get hide => 'Hide';

  @override
  String get viewAll => 'View all';

  @override
  String get groupsLabel => 'Groups';

  @override
  String get newLabel => 'New';

  @override
  String get checkConnection => 'Check your internet connection and try again.';

  @override
  String get temperature => 'Temperature';

  @override
  String get humidity => 'Humidity';

  @override
  String get soilMoisture => 'Soil moisture';

  @override
  String get co2Label => 'CO₂';

  @override
  String get coLabel => 'CO';

  @override
  String get alcoholLabel => 'Alcohol';

  @override
  String get queuedWaiting => 'Waiting to send when you\'re back online';

  @override
  String queuedCountWaiting(String count) {
    return '$count waiting to send';
  }

  @override
  String get voiceHoldSubtitle => 'Hold to speak, release to send';

  @override
  String get robiCommandsSubtitle => 'Everything you can say to Robi';

  @override
  String get englishLabel => 'English';

  @override
  String shePlan(String plan) {
    return 'SHE $plan';
  }

  @override
  String get googleLabel => 'Google';

  @override
  String get appleLabel => 'Apple';

  @override
  String get telebirr => 'Telebirr';

  @override
  String get cbeBirr => 'CBE Birr';

  @override
  String get cardsLabel => 'Cards';

  @override
  String get cannotLoadScene => 'Cannot load this scene';

  @override
  String get sceneNotFound => 'Scene not found';

  @override
  String get sceneNotFoundBody =>
      'It may have been deleted. Pull back to refresh the list.';

  @override
  String get backToScenes => 'Back to Scenes';

  @override
  String get scenesSubtitle => 'One tap sets a whole mood';

  @override
  String get powerLabel => 'Power';

  @override
  String actionNumber(String n) {
    return 'Action $n';
  }

  @override
  String get searchDevices => 'Search devices…';

  @override
  String get automationWord => 'Automation';

  @override
  String enabledCount(String enabled, String total) {
    return '$enabled/$total enabled';
  }

  @override
  String get torch => 'Torch';

  @override
  String planNoFeature(String name) {
    return 'Your current plan doesn\'t include $name.';
  }

  @override
  String planLimitReached(String name, String used, String limit) {
    return 'You\'ve reached your plan\'s limit for $name ($used of $limit).';
  }

  @override
  String planLimitReachedPlain(String name) {
    return 'You\'ve reached your plan\'s limit for $name.';
  }

  @override
  String featureRestricted(String name) {
    return '$name is currently restricted on your account. Contact support if that looks wrong.';
  }

  @override
  String featureUnavailableNow(String name) {
    return '$name isn\'t available right now.';
  }

  @override
  String get cards => 'Cards';

  @override
  String get operatorIs => 'is';

  @override
  String get operatorIsNot => 'is not';

  @override
  String get yourPlan => 'Your plan';

  @override
  String planRenewsOn(String date) {
    return 'Renews $date';
  }

  @override
  String planExpiresOn(String date) {
    return 'Expires $date';
  }

  @override
  String get planStatusFree => 'Free plan';

  @override
  String get planStatusActive => 'Active';

  @override
  String get planStatusTrialing => 'Trial';

  @override
  String get planStatusPastDue => 'Payment past due';

  @override
  String get planStatusCanceled => 'Cancelled';

  @override
  String get planStatusExpired => 'Expired';

  @override
  String get planStatusPaused => 'Paused';

  @override
  String get planUsage => 'Usage';

  @override
  String get automations => 'Automations';

  @override
  String get homes => 'Homes';

  @override
  String get planQuotaUnlimited => 'Unlimited';

  @override
  String planQuotaUsedOfLimit(String used, String limit) {
    return '$used / $limit';
  }

  @override
  String get upgrade => 'Upgrade';

  @override
  String get viewPlans => 'View plans';

  @override
  String get energyLockedTitle => 'Energy monitoring';

  @override
  String get energyLockedBody =>
      'Your current plan doesn\'t include energy monitoring.';

  @override
  String get featureScenes => 'scenes';

  @override
  String get featureDevices => 'devices';

  @override
  String get featureMembers => 'members';

  @override
  String get featureWakeWord => 'the hands-free wake word';

  @override
  String get featureVoiceControl => 'የድምፅ ቁጥጥር';

  @override
  String get featureBackgroundListening => 'always-on listening';

  @override
  String get featureCustomCommands => 'custom voice commands';

  @override
  String get featureEnergyMonitoring => 'energy monitoring';

  @override
  String get planGrants => 'የንቁ ስጦታዎች';

  @override
  String get planBonus => 'ስጦታ';

  @override
  String get planGift => 'ስጦታ';

  @override
  String planGrantUntil(String date) {
    return 'እስከ $date';
  }

  @override
  String get planQuotaOverTitle => 'ከእቅድዎ ገደብ በላይ';

  @override
  String planQuotaOverUntil(String date) {
    return 'ተጨማሪዎቹ በ$date ይቆማሉ።';
  }

  @override
  String get planQuotaChooseCta => 'የሚቀጥሉትን ይምረጡ';

  @override
  String get quotaKeepersTitle => 'የሚቀጥሉትን ይምረጡ';

  @override
  String get quotaKeepersHint =>
      'ያልተመረጡት በሚሰጠው ችሮታ ጊዜ ሲያበቃ ይቆማሉ። ምንም አይሰረዝም — እቅድን ማሳደግ፣ ጉርሻ ወይም ሌሎችን ማጥፋት ሲመለሱ ይነሳሉ።';

  @override
  String quotaKeepersSelected(String count, String limit) {
    return '$count / $limit ተመርጧል';
  }

  @override
  String get quotaKeepersSave => 'ምርጫዎን አስቀምጡ';

  @override
  String get quotaKeepersSaved => 'ተቀምጧል — ምርጫዎ ወዲያውኑ ይተገበራል';

  @override
  String get quotaKeepersFailed => 'ማስቀመጥ አልተቻለም — እንደገና ይሞክሩ';

  @override
  String get quotaPausedBadge => 'ቆሟል';

  @override
  String get quotaKeeperBadge => 'ይቀጥላል';

  @override
  String quotaPausedCount(String n) {
    return '$n ቆሟል';
  }

  @override
  String get quotaAllWithin => 'በእቅድዎ ውስጥ ነዎት — ለመምረጥ ምንም የለም።';
}
