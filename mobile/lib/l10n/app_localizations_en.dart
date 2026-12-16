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
  String get rememberMe => 'Remember me';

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
  String get planDetailsInPlans => 'See the full plan details under Plans';

  @override
  String get billedMonthly => 'Billed monthly';

  @override
  String get billedAnnually => 'Billed once a year';

  @override
  String get currentPlan => 'Current plan';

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
  String get featureVoiceControl => 'voice control';

  @override
  String get featureBackgroundListening => 'always-on listening';

  @override
  String get featureCustomCommands => 'custom voice commands';

  @override
  String get featureEnergyMonitoring => 'energy monitoring';

  @override
  String get planGrants => 'Active bonuses';

  @override
  String get planBonus => 'Bonus';

  @override
  String get planGift => 'Gift';

  @override
  String planGrantUntil(String date) {
    return 'until $date';
  }

  @override
  String get planQuotaOverTitle => 'Over your plan limit';

  @override
  String planQuotaOverUntil(String date) {
    return 'The excess pauses on $date.';
  }

  @override
  String get planQuotaChooseCta => 'Choose what stays active';

  @override
  String get quotaKeepersTitle => 'Choose what stays active';

  @override
  String get quotaKeepersHint =>
      'Unchecked resources pause when the grace window ends. Nothing is deleted — upgrading, a bonus or deleting others brings them back.';

  @override
  String quotaKeepersSelected(String count, String limit) {
    return '$count / $limit selected';
  }

  @override
  String get quotaKeepersSave => 'Save choices';

  @override
  String get quotaKeepersSaved => 'Saved — your choices apply immediately';

  @override
  String get quotaKeepersFailed => 'Could not save — try again';

  @override
  String get quotaPausedBadge => 'paused';

  @override
  String get quotaKeeperBadge => 'keeping';

  @override
  String quotaPausedCount(String n) {
    return '$n paused';
  }

  @override
  String get quotaAllWithin => 'You\'re within your plan — nothing to choose.';
}
