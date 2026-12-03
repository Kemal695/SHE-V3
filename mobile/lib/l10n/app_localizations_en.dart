// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Smart Home Ethiopia';

  @override
  String get login => 'Login';

  @override
  String get register => 'Register';

  @override
  String get email => 'Email';

  @override
  String get password => 'Password';

  @override
  String get fullName => 'Full Name';

  @override
  String get phone => 'Phone';

  @override
  String get dashboard => 'My Home';

  @override
  String get addDevice => 'Add Device';

  @override
  String get settings => 'Settings';

  @override
  String get logout => 'Logout';

  @override
  String get language => 'Language';

  @override
  String get energy => 'Energy';

  @override
  String get currentPower => 'Current Power';

  @override
  String get cost => 'Cost';

  @override
  String get noDevices => 'No devices yet';

  @override
  String get addFirstDevice => 'Add your first SHE device to get started';

  @override
  String get provisioning => 'Add Device';

  @override
  String get scanQrCode => 'Scan the QR code on your device';

  @override
  String get macAddress => 'MAC Address';

  @override
  String get pop => 'PoP (9-digit)';

  @override
  String get wifiNetwork => 'Wi-Fi Network';

  @override
  String get wifiPassword => 'Wi-Fi Password';

  @override
  String get startProvisioning => 'Start Provisioning';

  @override
  String get online => 'Online';

  @override
  String get offline => 'Offline';

  @override
  String get device => 'Device';

  @override
  String get error => 'Error';

  @override
  String get members => 'Members';

  @override
  String get membersSubtitle => 'People who can control this home';

  @override
  String get noMembers => 'No members yet';

  @override
  String get noMembersHint =>
      'Invite someone by email to share control of this home.';

  @override
  String get addMember => 'Add Member';

  @override
  String get memberEmailHint => 'member@example.com';

  @override
  String get role => 'Role';

  @override
  String get remove => 'Remove';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get removeMemberTitle => 'Remove member';

  @override
  String removeMemberConfirm(String email) {
    return 'Remove $email from this home?';
  }

  @override
  String get roleOwner => 'Owner';

  @override
  String get roleAdmin => 'Admin';

  @override
  String get roleMember => 'Member';

  @override
  String get roleGuest => 'Guest';

  @override
  String memberAdded(String email) {
    return '$email added';
  }

  @override
  String get memberRemoved => 'Member removed';

  @override
  String get memberRoleUpdated => 'Role updated';

  @override
  String get emailRequired => 'Email is required';

  @override
  String get emailInvalid => 'Enter a valid email address';

  @override
  String get telemetry => 'Telemetry';

  @override
  String get refresh => 'Refresh';

  @override
  String get latestReadings => 'Latest readings';

  @override
  String get samples => 'samples';

  @override
  String get trend => 'Trend';

  @override
  String get needMoreSamples => 'Need at least two samples to draw a trend.';

  @override
  String get noTelemetryYet => 'No telemetry recorded for this node yet.';

  @override
  String get upgradeToPremium => 'Upgrade to Premium';

  @override
  String get upgradeToFamily => 'Upgrade to Family';

  @override
  String get b2cPremium => 'Premium';

  @override
  String get b2cFamily => 'Family';

  @override
  String get b2cFree => 'Free';

  @override
  String get payViaTelebirr => 'Pay via Telebirr';

  @override
  String get acceptedPaymentMethods => 'Accepted: Telebirr, CBE Birr, Cards';

  @override
  String get unlimitedDevices => 'Unlimited devices';

  @override
  String get automationsAndScenes => 'Automations + scenes';

  @override
  String get otaUpdates => 'OTA updates';

  @override
  String get energyMonitoring => 'Energy monitoring';

  @override
  String get anomalyAlerts => 'Anomaly alerts';

  @override
  String get fiveMembersShared => '5 members + shared homes';

  @override
  String get prioritySupport => 'Priority support';

  @override
  String get energyMonitoringNotAvailable =>
      'Energy monitoring is available on SHE-R8 and SHE-R16. Your SHE-R4 device does not have a power sensor.';

  @override
  String get todaySummary => 'Today\'s Summary';

  @override
  String get sevenDayHistory => '7-Day History';

  @override
  String get fourteenDayHistory => '14-Day History';

  @override
  String get thirtyDayHistory => '30-Day History';

  @override
  String get anomalyDetection => 'Anomaly Detection';

  @override
  String get monthlyProjection => 'Monthly Projection';

  @override
  String get atCurrentRate => 'At current rate, you\'ll use';

  @override
  String get thisMonth => 'this month';

  @override
  String get powerSpikeDetected => 'Power spike detected';

  @override
  String get powerConsumptionHigh =>
      'Your power consumption is 3× higher than usual';

  @override
  String get scenesRowTitle => 'Scenes';

  @override
  String get goodMorning => 'Good Morning';

  @override
  String get leavingHome => 'Leaving Home';

  @override
  String get movieNight => 'Movie Night';

  @override
  String get sleepMode => 'Sleep Mode';

  @override
  String get voiceControl => 'Voice Control';

  @override
  String get heySheba => 'Hey Sheba';

  @override
  String get voiceListening => 'Listening...';

  @override
  String get voiceProcessing => 'Processing...';

  @override
  String get voiceLastIntent => 'Last Command';

  @override
  String get voiceConfidence => 'Confidence';

  @override
  String get voiceNotAvailable => 'Voice control is available on SHE-R16 only';

  @override
  String get selectTheme => 'Theme';

  @override
  String get darkMode => 'Dark Mode';

  @override
  String get lightMode => 'Light Mode';

  @override
  String get systemTheme => 'System';

  @override
  String get useEthiopianCalendar => 'Use Ethiopian Calendar';

  @override
  String get twoFactorAuth => 'Two-Factor Authentication';

  @override
  String get mfaComingSoon => 'Enable MFA (coming in Phase 5B)';

  @override
  String get selectLanguage => 'Select Language';

  @override
  String get amharic => 'አማርኛ (Amharic)';

  @override
  String get english => 'English';

  @override
  String get retry => 'Retry';

  @override
  String get failedToLoadDevices => 'Failed to load devices';

  @override
  String get cannotDeleteOwnAccount => 'Cannot delete your own account';

  @override
  String get weakPassword =>
      'Password must be at least 12 characters with 1 uppercase, 1 lowercase, 1 digit, 1 special character';

  @override
  String get invalidEmail => 'Invalid email address';

  @override
  String get invalidPhone =>
      'Ethiopian phone format: +2519XXXXXXXX or 09XXXXXXXX';

  @override
  String get donatedHaveAccount => 'Already have an account? Login';

  @override
  String get noAccountRegister => 'Don\'t have an account? Register';

  @override
  String get loading => 'Loading';

  @override
  String get skip => 'Skip';

  @override
  String get next => 'Next';

  @override
  String get getStarted => 'Get Started';

  @override
  String get haveAccount => 'I already have an account';

  @override
  String get welcomeBack => 'Welcome back';

  @override
  String get signInSubtitle => 'Sign in to control your home';

  @override
  String get emailOrPhone => 'Email or phone';

  @override
  String get emailHint => 'you@example.com';

  @override
  String get forgotPassword => 'Forgot password?';

  @override
  String get or => 'or';

  @override
  String get google => 'Google';

  @override
  String get apple => 'Apple';

  @override
  String get noAccount => 'Don\'t have an account?';

  @override
  String get signingIn => 'Signing in…';

  @override
  String get ob1Title => 'Your home, in your hand';

  @override
  String get ob1Body =>
      'Control lights, sockets and appliances from anywhere in Ethiopia.';

  @override
  String get ob2Title => 'Built for Ethiopian homes';

  @override
  String get ob2Intro => 'Everything you need to run a modern smart home.';

  @override
  String get ob3Title2 => 'Ready when you are';

  @override
  String get ob3Body2 => 'Set up your first SHE device in under two minutes.';

  @override
  String get featRemote => 'Remote control';

  @override
  String get featRemoteBody => 'Turn anything on or off from your phone';

  @override
  String get featEnergyM => 'Energy monitoring';

  @override
  String get featEnergyMBody => 'See what each device costs you in ETB';

  @override
  String get featAuto => 'Automations';

  @override
  String get featAutoBody => 'Schedules, scenes and triggers';

  @override
  String get navHome => 'Home';

  @override
  String get navDevices => 'Devices';

  @override
  String get navAutomations => 'Automations';

  @override
  String get navEnergy => 'Energy';

  @override
  String get navMore => 'More';

  @override
  String get moreTitle => 'More';

  @override
  String get settingsSubtitle => 'Language, server, account';

  @override
  String get notifications => 'Notifications';

  @override
  String get unread => 'unread';

  @override
  String get markAllRead => 'Mark all read';

  @override
  String get noNotifications => 'No notifications yet';

  @override
  String get activate => 'Activate';

  @override
  String get otaTitle => 'Firmware update';

  @override
  String get otaSubtitle => 'Check for and install device updates';

  @override
  String get otaDevices => 'Devices';

  @override
  String get otaUpdating => 'Updating firmware';

  @override
  String otaRollingOut(String version) {
    return 'Version $version is rolling out. Keep the devices powered on.';
  }

  @override
  String get otaUpToDate => 'Up to date';

  @override
  String otaAllRunning(String version) {
    return 'Every device is running $version.';
  }

  @override
  String get otaNoneAvailable => 'No firmware updates are available.';

  @override
  String otaReadyToInstall(String version) {
    return 'Version $version is ready to install.';
  }

  @override
  String get otaRolloutIncomplete => 'The rollout did not complete.';

  @override
  String get otaAdminHint =>
      'An admin can start a new rollout from the admin console.';

  @override
  String get otaNoDevicesTitle => 'No devices';

  @override
  String get otaNoDevicesBody =>
      'Devices appear here once they report to this home.';

  @override
  String get otaDeviceFallback => 'Device';

  @override
  String get otaUnknown => 'Unknown';

  @override
  String otaFirmware(String version) {
    return 'Firmware $version';
  }

  @override
  String get otaAbort => 'Abort rollout';

  @override
  String otaInstall(String version) {
    return 'Install $version';
  }

  @override
  String get otaStatusUpdated => 'Updated';

  @override
  String get otaStatusUpdating => 'Updating';

  @override
  String get otaStatusWaitingApproval => 'Waiting for approval';

  @override
  String get otaStatusApproved => 'Approved';

  @override
  String get otaStatusDeclined => 'Declined';

  @override
  String get otaStatusFailed => 'Failed';

  @override
  String get otaStatusUpToDate => 'Up to date';

  @override
  String get otaUpdateFailed => 'Update failed';

  @override
  String get otaUpdateAborted => 'Update aborted';

  @override
  String get gateTitle => 'Gate control';

  @override
  String get gateSubtitle => 'Open, close or stop the gate';

  @override
  String get gateOpen => 'Open';

  @override
  String get gateClose => 'Close';

  @override
  String get gateStop => 'Stop';

  @override
  String get gateStatusOpen => 'Open';

  @override
  String get gateStatusClosed => 'Closed';

  @override
  String get gateStatusStopped => 'Stopped';

  @override
  String get gateStatusIdle => 'Idle';

  @override
  String get gateStatusUnknown => 'Unknown';

  @override
  String get gateStatusOpening => 'Opening…';

  @override
  String get gateStatusClosing => 'Closing…';

  @override
  String get gateStatusStopping => 'Stopping…';

  @override
  String get gateCurrentState => 'Current state';

  @override
  String get gateCommandQueued => 'Command sent';

  @override
  String gateOffline(Object name) {
    return '$name is offline — the command was not sent.';
  }

  @override
  String gateCommandError(Object error) {
    return 'Gate command failed: $error';
  }

  @override
  String get offlineTitle => 'You\'re offline';

  @override
  String get offlineBody =>
      'Showing cached data. We\'ll reconnect automatically.';

  @override
  String get offlineRetry => 'Retry';

  @override
  String get offlineDismiss => 'Dismiss';

  @override
  String get queuedTitle => 'Queued commands';

  @override
  String get queuedSubtitle => 'Waiting to send when you\'re back online';

  @override
  String get queuedEmptyTitle => 'Nothing queued';

  @override
  String get queuedEmptyBody =>
      'Commands you send while offline wait here and go out automatically.';

  @override
  String get queuedSendAll => 'Send all';

  @override
  String get queuedClear => 'Clear';

  @override
  String get errorWidgetMessage =>
      'Something went wrong. Restart the app if this persists.';

  @override
  String get splashWordmark1 => 'Smart Home';

  @override
  String get splashWordmark2 => 'Ethiopia';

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
  String get sceneDefaultName => 'Scene';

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
