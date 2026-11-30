package et.she.v3.controller;

import org.springframework.http.CacheControl;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * The return hop for Chapa checkout (Wave 1, P0-1).
 *
 * <p>Chapa validates {@code return_url} and rejects custom schemes with
 * 400 "The return url must be a valid URL" (measured 2026-11-29), so the app
 * cannot ask Chapa to redirect straight to {@code she-app://}. It points Chapa
 * at this https URL instead, and this page hands the browser back to the app.
 *
 * <p>The page carries NO security weight. It is a static redirect: no token,
 * no payment id, no state. Anyone may call it; the worst they can do is open
 * their own app. Activation still happens only through
 * {@code /api/v3/payments/verify/{txRef}} or the signed webhook, both of which
 * check the amount and claim the payment atomically — so a forged visit here
 * grants nothing.
 *
 * <p>Two ways back, deliberately: an immediate JS redirect (the normal path)
 * plus a visible link, because some in-app browsers and Android custom-tab
 * handoffs silently drop an auto-navigation to an unregistered scheme. The
 * customer is never left on a blank page wondering whether they paid.
 */
@RestController
public class PaymentReturnController {

    // The callback the app registers (AndroidManifest intent-filter +
    // iOS CFBundleURLTypes) and the scheme flutter_web_auth_2 listens for.
    // Written literally in the page below; kept here so a scheme change has
    // one obvious place to look.
    private static final String PAGE = """
            <!doctype html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="robots" content="noindex">
            <title>Returning to SHE</title>
            <style>
              :root { color-scheme: light dark; }
              body {
                margin: 0; min-height: 100vh; display: flex;
                align-items: center; justify-content: center;
                font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
                background: #0f1115; color: #f2f4f8; padding: 24px;
              }
              main { max-width: 380px; text-align: center; }
              h1 { font-size: 20px; font-weight: 600; margin: 0 0 8px; }
              p { font-size: 15px; line-height: 1.5; color: #9aa4b2; margin: 0 0 24px; }
              a {
                display: inline-block; padding: 14px 28px; border-radius: 12px;
                background: #2f6df6; color: #fff; font-size: 16px; font-weight: 600;
                text-decoration: none;
              }
              a:active { opacity: .85; }
              .hint { font-size: 13px; color: #6b7480; margin: 20px 0 0; }
            </style>
            </head>
            <body>
              <main>
                <h1>Payment received</h1>
                <p>Taking you back to the SHE app&hellip;</p>
                <a id="return" href="she-app://payments/success">Return to app</a>
                <p class="hint">If the app does not open, tap the button above.
                Your payment is already recorded &mdash; the app will confirm it.</p>
              </main>
              <script>
                // Immediate hand-back. Wrapped because a browser that does not
                // know the scheme throws instead of navigating, and the visible
                // button below must survive that.
                (function () {
                  try { window.location.replace("she-app://payments/success"); }
                  catch (e) { /* the link is the fallback */ }
                })();
              </script>
            </body>
            </html>
            """;

    @GetMapping(value = "/payments/return", produces = MediaType.TEXT_HTML_VALUE)
    public ResponseEntity<String> returnToApp() {
        return ResponseEntity.ok()
                // A stale hop page is worse than none: never cache it.
                .cacheControl(CacheControl.noStore())
                .contentType(MediaType.TEXT_HTML)
                .body(PAGE);
    }
}
