# Distribution and OAuth registration

Omagma is [MIT-licensed](../LICENSE). Releases include [third-party notices](../LICENSES/README.md).
Install the [Linux](INSTALL.md) or [Mac](MACOS.md) package without a compiler.

## Use your own Google project

Omagma connects directly to Google. Each user [registers a Desktop app](SETUP.md#register-omagma-with-google)
and approves each account locally. A terminal-only installation needs one
client. If you also use the bar, give it a separate read-only client in the
same project.

## When sign-ins expire

Google’s [seven-day expiry](https://developers.google.com/identity/protocols/oauth2#expiration)
applies to both bar and terminal sign-ins under **External → Testing**.
[Reconnect](SETUP.md#reconnect-or-change-permissions) when needed. Production
removes this specific limit. Other expiry and revocation rules still apply.

## Before sharing a registration

Publishing source or selecting **Production** does not establish Google
verification. A public client needs maintained identity, support and privacy
information and any required review.

- Google classifies [`gmail.readonly` and `gmail.modify`](https://developers.google.com/workspace/gmail/api/auth/scopes)
  as restricted and `gmail.send` as sensitive.
- Contact changes use [`contacts`](https://developers.google.com/identity/protocols/oauth2/scopes#people).
  For reading alone, use `contacts.readonly`.
- Check [verification requirements and exceptions](https://support.google.com/cloud/answer/13464323?hl=en).
  Internal clients serve only the owning organization.

Keep real mail, credentials, private configuration and raw receipts out of
[releases](RELEASING.md). See [privacy](PRIVACY.md).
