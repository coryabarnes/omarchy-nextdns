# NextDNS for Omarchy

A bar icon that shows whether your lookups are really going to
[NextDNS](https://nextdns.io) over encrypted DNS-over-TLS. One click opens a
card with the details.

![The NextDNS card, open below its bar icon](preview.png)

*The screenshot uses sample data, not a real profile.*

- **The verdict**: Protected, Not protected (and why), or Offline.
- **Four checks**: the clock is synced, DNS-over-TLS is on, lookups answer
  (and how fast), and NextDNS's own test confirms it is answering.
- **Lookup speed** over the last checks, and when the last problem was and
  how long it lasted.
- **Blocked today**, the share of lookups that was, and the three most
  blocked domains, if you add an API key (below).
- **Public Wi-Fi help**: a hotel or café sign-in page can't load through
  encrypted DNS. When that looks like the problem, the card says so and offers
  a button that opens the router's page by its address.
- **Notifications** when protection breaks (only if it is still broken 20
  seconds later, so Wi-Fi reconnecting stays quiet) and when it comes back.

## Install

Built and tested on Omarchy 4.6.

```bash
omarchy plugin add https://github.com/coryabarnes/omarchy-nextdns --enable
```

The widget only reports on your setup; it doesn't change it. It expects
systemd-resolved (Omarchy's default) to send every lookup to NextDNS over
DNS-over-TLS. If yours doesn't yet, see the next section.

## Sending your DNS to NextDNS

Omarchy's `omarchy dns` menu doesn't offer DNS-over-TLS to NextDNS, so this is
a few files by hand. Don't use that menu afterwards: it would replace them.

Find your profile ID on [my.nextdns.io](https://my.nextdns.io) (six letters
and digits, such as `abc123`). Optionally pick a short name for this
computer, such as `Laptop`: NextDNS then shows its lookups separately, and the
card counts this computer's blocked lookups on their own.

`/etc/systemd/resolved.conf.d/30-nextdns.conf`, with your name and profile ID
in place of `Laptop-abc123` (or just `abc123` without a name):

```ini
[Resolve]
DNS=45.90.28.0#Laptop-abc123.dns.nextdns.io
DNS=2a07:a8c0::#Laptop-abc123.dns.nextdns.io
DNS=45.90.30.0#Laptop-abc123.dns.nextdns.io
DNS=2a07:a8c1::#Laptop-abc123.dns.nextdns.io
DNSOverTLS=yes
Domains=~.
FallbackDNS=
```

`DNSOverTLS=yes` is strict: if the encrypted connection can't be made,
lookups fail rather than going out unencrypted. `FallbackDNS=` (empty) stops
resolved from quietly using its built-in public servers.

Then:

```bash
sudo systemctl restart systemd-resolved
resolvectl status | head -20
```

Two optional extras that make it sturdier:

- **Ignore the router's DNS.** NetworkManager hands each network's DNS servers
  to resolved. Under strict DNS-over-TLS those can't be used anyway, but they
  show up in `resolvectl`. To stop it, `/etc/NetworkManager/conf.d/30-nextdns.conf`:

  ```ini
  [main]
  dns=none
  systemd-resolved=false
  ```

  then `sudo systemctl restart NetworkManager`.

- **A clock that can always be set.** DNS-over-TLS needs a correct clock to
  check certificates, and setting the clock normally needs DNS. If the clock
  is ever badly wrong (a flat CMOS battery), neither can start. Time servers
  by address break that loop: `/etc/systemd/timesyncd.conf.d/30-ntp-by-ip.conf`:

  ```ini
  [Time]
  NTP=216.239.35.0 216.239.35.4 216.239.35.8 216.239.35.12
  FallbackNTP=time.google.com
  ```

  then `sudo systemctl restart systemd-timesyncd`. The card's "Clock synced"
  line shows when this is the problem.

To undo all of it, delete the files you added and restart the same services.

## Blocked today (optional)

The blocked count needs a NextDNS API key, from my.nextdns.io under
**Account**. It is kept in a file only you can read, and curl reads it from
there, so it never appears on a command line or in the plugin's folder:

```bash
mkdir -p ~/.config/nextdns-widget && chmod 700 ~/.config/nextdns-widget
read -rsp 'NextDNS API key: ' k && printf 'X-Api-Key: %s\n' "$k" > ~/.config/nextdns-widget/api-header && chmod 600 ~/.config/nextdns-widget/api-header; unset k
```

Without the file, that part of the card stays hidden and the API is never
contacted. The key can read your NextDNS logs and change your settings, so
don't share the file.

## Using it

| On the bar | |
|---|---|
| Click | Open or close the card |
| Right-click | Check again now |
| Middle-click | Open the NextDNS dashboard |

The card's buttons: **Recheck**, **Retry DNS** (shown when something is
wrong: resets resolved's view of the servers and flushes its cache), and
**NextDNS logs** (opens the dashboard).

## What it contacts, and how often

- `https://test.nextdns.io`: NextDNS's own check of which server answered and
  over which protocol. Every 5 minutes while healthy, every 30 seconds while
  something is wrong, and a few seconds after the network changes.
- One test lookup of `nextdns.io` through resolved, at the same times.
- `https://api.nextdns.io`, every 15 minutes, only if you saved an API key.

Every answer is size-limited, times out, and is checked against a strict
shape before it is shown; nothing from the network is ever run.

To turn all background checking off, so the widget checks only when you open
the card or right-click it:

```bash
omarchy bar set io.github.coryabarnes.nextdns backgroundChecks false
```

(`true` turns it back on.) With checking off, the icon only knows what the
last check you asked for found, so it won't notice or announce a problem by
itself.

Each check is kept, one short line each (time, lookup speed, verdict), in
`~/.local/state/nextdns-widget/history`, capped at 400 lines. It draws the
speed graph and the "last problem" line.

## Remove

```bash
omarchy plugin remove io.github.coryabarnes.nextdns
```

Then delete `~/.config/nextdns-widget` (your API key) and
`~/.local/state/nextdns-widget` if you like. Your DNS setup stays as it is;
see "Sending your DNS to NextDNS" to undo it.

## Tests

`tests/run.sh` runs the check and stats scripts against fake system tools and
fake NextDNS answers, hostile ones included; `node tests/parse.test.js` checks
that only well-formed values reach the card. Both run on every push.

## License

MIT. Not affiliated with NextDNS.
