'use client';

// =============================================================================
// SHE V3 Admin — Settings (local-first kit — FULL REPLACEMENT)
// =============================================================================
// The repo page was a mockup: uncontrolled inputs, a hardcoded email, dead
// "Save Profile" / "Update Password" buttons and a fake "Enabled" MFA badge.
// Only Logout worked. This replacement wires every card to the backend's
// existing self-service API (see lib/api/account.ts):
//
//   Profile  → GET /auth/me + PATCH /auth/me
//   Password → POST /auth/password-reset/request + /confirm (the backend's
//              only password-change flow; with no SMTP the token returns
//              in-band and the change completes in-console)
//   MFA      → GET /auth/mfa/status + enroll (secret + otpauth URI) → confirm
//              (recovery codes shown ONCE) / disable (password required)
// =============================================================================

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  User, Lock, Shield, ShieldCheck, LogOut, Mail, Phone, Save,
  Copy, CheckCircle2, KeyRound,
} from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import { authApi } from '@/lib/api/auth';
import { accountApi, validatePassword } from '@/lib/api/account';
import {
  Card, CardHeader, CardBody, Button, Input, Select, PageHeader, Badge,
  Skeleton, ErrorState, Modal,
} from '@/lib/components/ui';

export default function SettingsPage() {
  const router = useRouter();

  const handleLogout = async () => {
    try {
      await authApi.logout();
    } catch {}
    router.push('/login');
  };

  return (
    <>
      <PageHeader title="Settings" description="Manage your profile, password, and security" />
      <div className="max-w-2xl space-y-6">
        <ProfileCard />
        <PasswordCard />
        <MfaCard />
        <Card>
          <CardBody>
            <Button variant="danger" onClick={handleLogout}>
              <LogOut className="w-4 h-4" /> Logout
            </Button>
          </CardBody>
        </Card>
      </div>
    </>
  );
}

// ---- Profile --------------------------------------------------------------------

function ProfileCard() {
  const queryClient = useQueryClient();
  const { data: meData, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['me'],
    queryFn: () => accountApi.me(),
  });
  const me = meData?.data;
  const user = me?.user;

  const [fullName, setFullName] = useState('');
  const [phone, setPhone] = useState('');
  const [language, setLanguage] = useState<'am' | 'en'>('en');
  const [saved, setSaved] = useState(false);

  // Sync local state when /auth/me (re)loads or changes after save.
  // Render-phase sync keyed on updated_at — same pattern the repo's BrandingTab
  // uses (its BUG-09 fix), avoiding a stale-form after invalidation refetch.
  const [syncedFrom, setSyncedFrom] = useState<string | null>(null);
  if (user && syncedFrom !== user.updated_at) {
    setSyncedFrom(user.updated_at);
    setFullName(user.full_name ?? '');
    setPhone(user.phone_number ?? '');
    setLanguage(user.preferred_language ?? 'en');
  }

  const mutation = useMutation({
    mutationFn: () => accountApi.updateProfile({
      full_name: fullName || undefined,
      phone_number: phone || undefined,
      preferred_language: language,
    }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['me'] });
      setSaved(true);
      setTimeout(() => setSaved(false), 2000);
    },
  });

  if (isLoading) return <Card><CardBody><Skeleton className="h-48" /></CardBody></Card>;
  if (isError || !user) {
    return <Card><CardBody><ErrorState message={friendlyError(error, 'Failed to load profile')} onRetry={() => refetch()} /></CardBody></Card>;
  }

  return (
    <Card>
      <CardHeader>
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2">
            <User className="w-4 h-4 text-primary" />
            <h2 className="font-semibold">Profile</h2>
          </div>
          {me?.tenant && <Badge variant="neutral">{me.tenant.name}</Badge>}
        </div>
      </CardHeader>
      <CardBody>
        <div className="space-y-4">
          <div>
            <label htmlFor="profile-full-name" className="block text-sm text-text-secondary mb-1">Full Name</label>
            <Input id="profile-full-name" value={fullName} onChange={e => setFullName(e.target.value)} placeholder="Your name" />
          </div>
          <div>
            <label htmlFor="profile-email" className="block text-sm text-text-secondary mb-1">Email (read-only)</label>
            <div className="relative">
              <Mail className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" />
              <Input id="profile-email" value={user.email} disabled className="pl-10 bg-background/50" />
            </div>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div>
              <label htmlFor="profile-phone" className="block text-sm text-text-secondary mb-1">Phone</label>
              <div className="relative">
                <Phone className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" />
                <Input id="profile-phone" value={phone} onChange={e => setPhone(e.target.value)} placeholder="+251911234567" className="pl-10" />
              </div>
            </div>
            <div>
              <label htmlFor="profile-language" className="block text-sm text-text-secondary mb-1">Preferred Language</label>
              <Select id="profile-language" value={language} onChange={e => setLanguage(e.target.value as 'am' | 'en')}>
                <option value="en">English</option>
                <option value="am">አማርኛ (Amharic)</option>
              </Select>
            </div>
          </div>
          {mutation.isError && (
            <p className="text-sm text-error">{friendlyError(mutation.error, 'Failed to save profile')}</p>
          )}
          <Button onClick={() => mutation.mutate()} loading={mutation.isPending}>
            <Save className="w-4 h-4" /> {saved ? 'Saved!' : 'Save Profile'}
          </Button>
        </div>
      </CardBody>
    </Card>
  );
}

// ---- Password -------------------------------------------------------------------

function PasswordCard() {
  // The backend's password-change path is the reset flow: request a single-use
  // 15-min token, then confirm with the new password. With SMTP configured the
  // token arrives by email; in this deployment (no mailer) the response carries
  // it (dev_token) so the whole change happens here.
  const [step, setStep] = useState<'idle' | 'confirm'>('idle');
  const [token, setToken] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirm, setConfirm] = useState('');
  const [error, setError] = useState('');
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  const { data: meData } = useQuery({ queryKey: ['me'], queryFn: () => accountApi.me() });
  const myEmail = meData?.data?.user.email ?? '';
  // ADM-01 fix — the card used to accept ANY editable email and then display
  // the dev_token the backend echoes when she.security.reset-token-echo is on:
  // any authenticated console user of any role could reset ANY account's
  // password (SUPER_ADMIN included). The field is now locked to the signed-in
  // user's own address, and the echoed token (if any) is never displayed —
  // the backend gate is the real fix; this is the console-side guard.
  const emailValue = myEmail;
  const [resetEchoNotice, setResetEchoNotice] = useState(false);

  const handleRequest = async () => {
    setError('');
    setBusy(true);
    try {
      const res = await accountApi.requestPasswordReset(emailValue);
      const devToken = res.data.dev_token ?? null;
      if (devToken) {
        // Token exists in the payload only when the (dev-only) echo flag is on.
        // Do NOT show it; tell the operator it was suppressed here.
        setResetEchoNotice(true);
      }
      setStep('confirm');
    } catch (e) {
      setError(friendlyError(e, 'Failed to request password reset'));
    } finally {
      setBusy(false);
    }
  };

  const pwError = validatePassword(newPassword);

  const handleConfirm = async () => {
    setError('');
    if (pwError) { setError(`New password: ${pwError}`); return; }
    if (newPassword !== confirm) { setError('Passwords do not match'); return; }
    setBusy(true);
    try {
      await accountApi.confirmPasswordReset(token, newPassword);
      setDone(true);
      setStep('idle');
      setNewPassword(''); setConfirm(''); setToken('');
    } catch (e) {
      setError(friendlyError(e, 'Failed to set new password (token expired? request a new one)'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <Card>
      <CardHeader>
        <div className="flex items-center gap-2">
          <Lock className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Change Password</h2>
        </div>
      </CardHeader>
      <CardBody className="space-y-4">
        {done && (
          <div className="flex items-center gap-2 p-3 rounded-lg bg-success/10 border border-success/30 text-sm text-success">
            <CheckCircle2 className="w-4 h-4" /> Password changed — use it on next login.
          </div>
        )}
        {step === 'idle' ? (
          <>
            <div>
              <label htmlFor="reset-account-email" className="block text-sm text-text-secondary mb-1">Account email (locked to your account)</label>
              <Input id="reset-account-email" value={emailValue} readOnly disabled aria-readonly="true" />
              <p className="text-xs text-text-secondary mt-1">
                A single-use reset token (15 min) is issued for YOUR address only.
                {resetEchoNotice && ' (Echoed dev token suppressed — check your email or dev logs.)'}
              </p>
            </div>
            {error && <p className="text-sm text-error">{error}</p>}
            <Button onClick={handleRequest} loading={busy} disabled={!emailValue}>
              <KeyRound className="w-4 h-4" /> Request reset token
            </Button>
          </>
        ) : (
          <>
            <div>
              <label htmlFor="reset-token" className="block text-sm text-text-secondary mb-1">Reset token</label>
              <Input id="reset-token" value={token} onChange={e => setToken(e.target.value)} placeholder="Paste the token from your email" className="font-mono" />
            </div>
            <div>
              <label htmlFor="reset-new-password" className="block text-sm text-text-secondary mb-1">New password</label>
              <Input id="reset-new-password" type="password" value={newPassword} onChange={e => setNewPassword(e.target.value)} />
              <p className={`text-xs mt-1 ${pwError && newPassword ? 'text-warning' : 'text-text-secondary'}`}>
                Min 12 chars: 1 upper, 1 lower, 1 digit, 1 special{pwError && newPassword ? ` — ${pwError}` : ''}
              </p>
            </div>
            <div>
              <label htmlFor="reset-confirm-password" className="block text-sm text-text-secondary mb-1">Confirm new password</label>
              <Input id="reset-confirm-password" type="password" value={confirm} onChange={e => setConfirm(e.target.value)} />
            </div>
            {error && <p className="text-sm text-error">{error}</p>}
            <div className="flex gap-3">
              <Button variant="secondary" onClick={() => setStep('idle')}>Back</Button>
              <Button onClick={handleConfirm} loading={busy} disabled={!token || !newPassword || !confirm}>
                Set new password
              </Button>
            </div>
          </>
        )}
      </CardBody>
    </Card>
  );
}

// ---- MFA ------------------------------------------------------------------------

function MfaCard() {
  const queryClient = useQueryClient();
  const { data: statusData, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['mfa-status'],
    queryFn: () => accountApi.mfaStatus(),
  });
  const enabled = statusData?.data.enabled ?? false;

  const [enrollOpen, setEnrollOpen] = useState(false);
  const [disableOpen, setDisableOpen] = useState(false);
  const [actionError, setActionError] = useState('');

  const refresh = () => {
    queryClient.invalidateQueries({ queryKey: ['mfa-status'] });
    queryClient.invalidateQueries({ queryKey: ['me'] });
  };

  if (isLoading) return <Card><CardBody><Skeleton className="h-36" /></CardBody></Card>;
  if (isError) {
    return <Card><CardBody><ErrorState message={friendlyError(error, 'Failed to load MFA status')} onRetry={() => refetch()} /></CardBody></Card>;
  }

  return (
    <Card>
      <CardHeader>
        <div className="flex items-center gap-2">
          {enabled ? <ShieldCheck className="w-4 h-4 text-success" /> : <Shield className="w-4 h-4 text-warning" />}
          <h2 className="font-semibold">Two-Factor Authentication</h2>
          <Badge variant={enabled ? 'success' : 'warning'}>{enabled ? 'Enabled' : 'Disabled'}</Badge>
        </div>
      </CardHeader>
      <CardBody>
        {enabled ? (
          <>
            <p className="text-sm text-text-secondary mb-4">
              Your account is protected with TOTP (Google Authenticator, Authy, FreeOTP).
              Disabling requires your password.
            </p>
            <Button variant="danger" size="sm" onClick={() => { setActionError(''); setDisableOpen(true); }}>
              Disable MFA
            </Button>
          </>
        ) : (
          <>
            <p className="text-sm text-text-secondary mb-4">
              Your account has no second factor. Enrolment takes one minute: scan the QR in
              your authenticator (or type the secret), confirm one code, save the recovery codes.
            </p>
            <Button size="sm" onClick={() => { setActionError(''); setEnrollOpen(true); }}>
              <KeyRound className="w-4 h-4" /> Enable MFA
            </Button>
          </>
        )}
        {actionError && <p className="text-sm text-error mt-3">{actionError}</p>}
      </CardBody>

      {enrollOpen && (
        <EnrollModal
          onClose={() => setEnrollOpen(false)}
          onDone={() => { setEnrollOpen(false); refresh(); }}
        />
      )}
      {disableOpen && (
        <DisableModal
          onClose={() => setDisableOpen(false)}
          onDone={() => { setDisableOpen(false); refresh(); }}
        />
      )}
    </Card>
  );
}

function EnrollModal({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const [phase, setPhase] = useState<'setup' | 'codes'>('setup');
  const [enroll, setEnroll] = useState<{ secret: string; otp_auth_uri: string } | null>(null);
  const [code, setCode] = useState('');
  const [recoveryCodes, setRecoveryCodes] = useState<string[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [copied, setCopied] = useState(false);

  const startEnroll = async () => {
    setLoading(true);
    setError('');
    try {
      const res = await accountApi.mfaEnroll();
      setEnroll(res.data);
    } catch (e) {
      setError(friendlyError(e, 'Failed to start enrolment'));
    } finally {
      setLoading(false);
    }
  };

  const confirmCode = async () => {
    setLoading(true);
    setError('');
    try {
      const res = await accountApi.mfaConfirm(code);
      if (res.data.recovery_codes?.length) {
        setRecoveryCodes(res.data.recovery_codes);
        setPhase('codes');
      } else {
        onDone();
      }
    } catch (e) {
      setError(friendlyError(e, 'Invalid code — check the authenticator and retry'));
    } finally {
      setLoading(false);
    }
  };

  const copyText = async (text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {}
  };

  return (
    <Modal open onClose={onClose} title="Enable two-factor authentication" size="lg">
      {phase === 'setup' ? (
        <div className="space-y-4">
          {!enroll ? (
            <>
              <p className="text-sm text-text-secondary">
                Start enrolment to generate a TOTP secret for your authenticator app.
              </p>
              {error && <p className="text-sm text-error">{error}</p>}
              <Button onClick={startEnroll} loading={loading}>Generate secret</Button>
            </>
          ) : (
            <>
              <div>
                <p className="text-sm text-text-secondary mb-1">Secret (type into your app if the QR will not scan)</p>
                <div className="flex gap-2">
                  <Input value={enroll.secret} readOnly className="font-mono" />
                  <Button variant="secondary" size="sm" onClick={() => copyText(enroll.secret)}>
                    {copied ? <CheckCircle2 className="w-4 h-4" /> : <Copy className="w-4 h-4" />}
                  </Button>
                </div>
                <p className="text-xs text-text-secondary mt-2 break-all font-mono">{enroll.otp_auth_uri}</p>
              </div>
              <div>
                <label htmlFor="mfa-confirm-code" className="block text-sm text-text-secondary mb-1">Enter the 6-digit code to confirm</label>
                <Input id="mfa-confirm-code" value={code} onChange={e => setCode(e.target.value.replace(/\D/g, '').slice(0, 6))} placeholder="123456" className="font-mono" inputMode="numeric" />
              </div>
              {error && <p className="text-sm text-error">{error}</p>}
              <div className="flex gap-3">
                <Button variant="secondary" onClick={onClose}>Cancel</Button>
                <Button onClick={confirmCode} loading={loading} disabled={code.length !== 6}>Confirm &amp; enable</Button>
              </div>
            </>
          )}
        </div>
      ) : (
        <div className="space-y-4">
          <p className="text-sm text-warning font-medium">Save these recovery codes now — they are shown only once.</p>
          <div className="grid grid-cols-2 gap-2 max-h-48 overflow-y-auto">
            {recoveryCodes.map(c => (
              <code key={c} className="text-xs bg-background border border-white/5 rounded-lg px-3 py-2 font-mono">{c}</code>
            ))}
          </div>
          <div className="flex gap-3">
            <Button variant="secondary" onClick={() => copyText(recoveryCodes.join('\n'))}>
              <Copy className="w-4 h-4" /> Copy all
            </Button>
            <Button onClick={onDone}><CheckCircle2 className="w-4 h-4" /> Done — saved</Button>
          </div>
        </div>
      )}
    </Modal>
  );
}

function DisableModal({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const [password, setPassword] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');

  const submit = async () => {
    setLoading(true);
    setError('');
    try {
      await accountApi.mfaDisable(password);
      onDone();
    } catch (e) {
      setError(friendlyError(e, 'Wrong password'));
    } finally {
      setLoading(false);
    }
  };

  return (
    <Modal open onClose={onClose} title="Disable two-factor authentication">
      <div className="space-y-4">
        <p className="text-sm text-text-secondary">
          Confirm your password to switch MFA off. Your account will rely on the password alone.
        </p>
        <Input type="password" value={password} onChange={e => setPassword(e.target.value)} placeholder="Password" autoFocus />
        {error && <p className="text-sm text-error">{error}</p>}
        <div className="flex gap-3">
          <Button variant="secondary" className="flex-1" onClick={onClose}>Cancel</Button>
          <Button variant="danger" className="flex-1" onClick={submit} loading={loading} disabled={!password}>
            Disable MFA
          </Button>
        </div>
      </div>
    </Modal>
  );
}
