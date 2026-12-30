# Mail::DMARC::Reporter

## Name

Mail::DMARC::Reporter - create and send DMARC aggregate reports from OpenDMARC history

## Synopsis

```perl
    use Mail::DMARC::Reporter;

    my $reporter = Mail::DMARC::Reporter->new(
            db => '/var/lib/dmarc-reporter/dmarc.sqlite',
    );

    my $imported = $reporter->import_history('/var/spool/opendmarc/history.dat');

    my $result = $reporter->send_reports(
            date => '2026-12-28',
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            from => 'dmarc-noreply@receiver.example',
            sendmail => '/usr/sbin/sendmail',
    );
```

## Description

This module is the receiving side of DMARC reporting.  It reads the flat
history file written by [OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
stores the messages in SQLite, builds RFC 7489 aggregate reports, and sends
them to the reporting addresses in the sending domain's DMARC record.

It does not check DMARC itself and it does not reject or quarantine mail.
OpenDMARC does that.  It needs SPF and DKIM results, from its own SPF support
and from an upstream DKIM check such as OpenDKIM.  Configure OpenDMARC with a
`HistoryFile`.  The default `RecordAllMessages` setting records only messages
whose `From:` domain published a DMARC record, which is what this module
needs.  Then add the
OpenDMARC milter to Sendmail and start it, and run the two programs in this
distribution from cron:

```
    dmarc-import-history --history /var/spool/opendmarc/history.dat \
            --db /var/lib/dmarc-reporter/dmarc.sqlite

    dmarc-send-reports --db /var/lib/dmarc-reporter/dmarc.sqlite \
            --org-name 'Example Receiver' --email dmarc@receiver.example \
            --from dmarc-noreply@receiver.example
```

The importer remembers the inode and byte offset of the history file in
SQLite, so each line is imported once.  If the file is truncated or replaced,
it starts again from the beginning.  A trailing line without a newline, and a
final record without its `action` line, are left for the next run.  A message
record is imported only when it has a valid `From:` domain, source address and
receipt time; messages for domains with no DMARC record are normally never
written by OpenDMARC.

Reports cover one UTC day.  The day starts at 00:00:00 UTC and ends at the next
00:00:00 UTC.  By default the day is yesterday in UTC.  Only messages that have
not been used in an earlier report are selected.  A report belongs to one policy
domain: the domain where the DMARC record was found.  The `header_from` value
in each record keeps the From: domain of the message.  Messages are grouped into
records by source address, disposition, DKIM and SPF alignment, `header_from`,
`envelope_from`, SPF result and DKIM signature results.  Each record has a
`count` of how many messages are in the group.

Only domains with a `mailto:` address in the `rua` tag of their DMARC record
get a report.

An address outside the policy domain and its subdomains is used only if its
domain agrees, by publishing a TXT record starting `v=DMARC1` at
`policy-domain._report._dmarc.address-domain` (RFC 7489 section 7.1).  That
record may give its own `rua`, which replaces the address if it is at the same
domain; an `rua` at any other domain is not used.  If DNS cannot answer, no
report is made for that policy domain and its messages are left unreported.

The size suffix that may follow a reporting address, such as
`!10m`, sets the maximum size of the report email.  The units `k`, `m`,
`g` and `t` are powers of two; without a unit the number is bytes.  The
limit applies to the complete email message, including headers and base64
encoding.  Each recipient gets its own report email, so its limit is
checked against that message.  A recipient whose limit is smaller than its
report email is not used.  If no recipient can accept the report, the domain is
recorded as `skipped` so its messages are not selected again.

The XML follows Appendix C of RFC 7489.  It includes `version`, `fo`,
`envelope_from` and the SPF `scope` element.  The attachment name uses the
RFC 7489 form `receiver!policy-domain!begin!end.xml.gz`, and the Subject
`Report-ID` is a message identifier.

Reports are sent as an email with a gzip-compressed XML attachment.  The
message is handed to sendmail with `-t -f` and the configured `from`
address.  The report is saved in SQLite before sending.  If sending fails, the
report has status `failed` and is tried again on the next run with the same
XML, without making a new report for the same messages.  A report that was sent
has status `sent`.

## Installation

The commands below are an example for Sendmail on Amazon Linux 2 with the
system Perl 5.16.3.  They use `mail.example.com` as the mail server host name,
`example.com` as the reporting domain, `/var/spool/opendmarc/history.dat` as
the history file and `/var/lib/dmarc-reporter/dmarc.sqlite` as the database.
Replace these names and paths with your own.  Use the package manager, service
manager, Sendmail configuration path and Perl installation that fit your
system.  The module itself only needs the OpenDMARC history file, a SQLite
database and a `sendmail` binary; it does not depend on these example paths.
Run the commands as a user with `sudo` access.

### Install OpenDMARC

Use the OpenDMARC package from your distribution when it includes SPF support
and writes a history file.  Otherwise, build OpenDMARC from source.  The
example below builds the 1.4.1.1 release tag on Amazon Linux 2.  Install the
build tools, then build and install OpenDMARC:

```
    sudo yum install -y gcc make autoconf automake libtool pkgconfig \
        sendmail-devel sendmail-cf curl tar

    cd /tmp
    curl -fsSLO https://github.com/trusteddomainproject/OpenDMARC/archive/refs/tags/rel-opendmarc-1-4-1-1.tar.gz
    rm -rf OpenDMARC-rel-opendmarc-1-4-1-1
    tar xzf rel-opendmarc-1-4-1-1.tar.gz
    cd OpenDMARC-rel-opendmarc-1-4-1-1

    autoreconf -fi
    ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
        --with-installdir=/usr --with-milter=/usr --with-spf --without-sql-backend

    make -j"$(nproc)"
    sudo make install

    echo /usr/lib | sudo tee /etc/ld.so.conf.d/opendmarc.conf >/dev/null
    sudo ldconfig
    /usr/sbin/opendmarc -V
```

The release tag is `rel-opendmarc-1-4-1-1`.  The `-V` output may show
`v1.4.1`; this tag is still the 1.4.1.1 merge-fix release.  If your
distribution already provides OpenDMARC with SPF support and a history file,
you can use that package instead and keep its configuration and service paths.

### Install the Perl Dependencies

The module needs Perl 5.16 or later with `DBI`, `DBD::SQLite` and `Net::DNS`.
Install them for the same Perl that will run the cron jobs.  Check that Perl
first:

```
    perl -MConfig -e 'print "$^X $Config{version} $Config{archname}\n"'
```

If your operating system provides matching packages for that Perl, install
them with your package manager.  On Amazon Linux 2 with the system Perl RPM,
the package names are `perl-DBI`, `perl-DBD-SQLite` and `perl-Net-DNS`:

```
    rpm -qf "$(command -v perl)"
    sudo yum install -y perl-DBI perl-DBD-SQLite perl-Net-DNS
    perl -MDBI -MDBD::SQLite -MNet::DNS -e 'print "DBI $DBI::VERSION, DBD::SQLite $DBD::SQLite::VERSION\n"'
```

On Debian or Ubuntu, the package names are usually `libdbi-perl`,
`libdbd-sqlite3-perl` and `libnet-dns-perl`.  Use the package names and
package manager for your system.

Use `cpanm` when `perl` is not the system Perl RPM, when the package manager
has no modules for that Perl, or when it is a different Perl such as one
installed from source or perlbrew.  A module built for another Perl version
will not load.  Install for that Perl with:

```
    PERL=/path/to/perl
    $PERL -MConfig -e 'print "perl=$^X version=$Config{version} script_dir=$Config{installscript}\n"'
    curl -fsSL https://cpanmin.us -o /tmp/cpanm
    sudo $PERL /tmp/cpanm DBI DBD::SQLite Net::DNS
    $PERL -MDBI -MDBD::SQLite -MNet::DNS -e 'print "DBI $DBI::VERSION, DBD::SQLite $DBD::SQLite::VERSION\n"'
```

If `$PERL` is a perlbrew Perl owned by your login user, omit `sudo` for
`cpanm` and `make install`.

### Configure OpenDMARC

If `/etc/opendmarc.conf` already exists, back it up first.  Create the
OpenDMARC user, directories, history file, configuration file and systemd
service:

```
    getent group opendmarc >/dev/null || sudo groupadd -r opendmarc
    getent passwd opendmarc >/dev/null || sudo useradd -r -g opendmarc \
        -d /var/spool/opendmarc -s /sbin/nologin \
        -c "OpenDMARC Milter" opendmarc

    sudo install -d -m 0750 -o opendmarc -g opendmarc /var/spool/opendmarc
    sudo install -d -m 0700 -o root -g root /var/lib/dmarc-reporter

    if ! sudo test -e /var/spool/opendmarc/history.dat; then
        sudo install -o opendmarc -g opendmarc -m 0640 \
            /dev/null /var/spool/opendmarc/history.dat
    fi

    sudo tee /etc/opendmarc.conf >/dev/null <<'EOF'
    AuthservID mail.example.com
    HistoryFile /var/spool/opendmarc/history.dat
    RecordAllMessages false
    RejectFailures false
    SPFSelfValidate true
    Socket inet:8893@localhost
    Syslog true
    UMask 007
    EOF
    sudo chown root:opendmarc /etc/opendmarc.conf
    sudo chmod 0640 /etc/opendmarc.conf

    sudo tee /etc/systemd/system/opendmarc.service >/dev/null <<'EOF'
    [Unit]
    Description=OpenDMARC milter
    After=network.target nss-lookup.target syslog.target

    [Service]
    Type=simple
    ExecStart=/usr/sbin/opendmarc -f -c /etc/opendmarc.conf
    User=opendmarc
    Group=opendmarc
    Restart=on-failure

    [Install]
    WantedBy=multi-user.target
    EOF

    sudo systemctl daemon-reload
    sudo systemctl enable --now opendmarc
    sudo systemctl status opendmarc --no-pager
```

`AuthservID` must be the same value that OpenDKIM uses, or a value that
OpenDMARC trusts.  The example uses `mail.example.com`.  If you change
`HistoryFile` or `Socket`, use the same values in the reporter commands and
Sendmail filter below.  If your system does not use systemd, start OpenDMARC
with its own service manager.

### Install OpenDKIM

OpenDMARC needs a DKIM filter to supply DKIM results.  OpenDKIM verifies
incoming signatures.  It does not need to sign outgoing mail for this module,
but you can keep your signing configuration if you already use OpenDKIM.

Install OpenDKIM with the package manager for your system.  For example, on
Amazon Linux 2 or another system with EPEL:

```
    sudo yum install -y opendkim
```

On Debian or Ubuntu, use `apt-get`:

```
    sudo apt-get install -y opendkim
```

If your system has no suitable package, build OpenDKIM from source.  The
example below builds version 2.10.3 on Amazon Linux 2:

```
    sudo yum install -y gcc make autoconf automake libtool pkgconfig openssl-devel sendmail-devel curl tar
    sudo yum install -y libbsd-devel || sudo yum install -y \
        https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/Packages/l/libmd-1.1.0-1.el7.x86_64.rpm \
        https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/Packages/l/libmd-devel-1.1.0-1.el7.x86_64.rpm \
        https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/Packages/l/libbsd-0.12.2-1.el7.x86_64.rpm \
        https://archives.fedoraproject.org/pub/archive/epel/7/x86_64/Packages/l/libbsd-devel-0.12.2-1.el7.x86_64.rpm

    cd /tmp
    curl -fsSLO https://github.com/trusteddomainproject/OpenDKIM/archive/refs/tags/rel-opendkim-2-10-3.tar.gz
    rm -rf OpenDKIM-rel-opendkim-2-10-3
    tar xzf rel-opendkim-2-10-3.tar.gz
    cd OpenDKIM-rel-opendkim-2-10-3
    autoreconf -fi
    ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var \
        --with-milter=/usr --without-sql-backend --without-openldap \
        --without-lua --without-unbound --without-libevent \
        --without-libmemcached --without-librrd --without-odbx \
        --without-sasl --without-lmdb --without-libcurl \
        --without-libjansson --without-tre
    make -j"$(nproc)"
    sudo make install
    echo /usr/lib | sudo tee /etc/ld.so.conf.d/opendkim.conf >/dev/null
    sudo ldconfig
    /usr/sbin/opendkim -V
```

If your package provides a service unit or configuration file, use its paths
and service.  The commands below create an example configuration in
`/etc/opendkim.conf` and a systemd service.  Back up an existing
`/etc/opendkim.conf` and merge these verification settings into it if you
already sign outgoing mail.  Change `AuthservID`, `Socket`, user names and
paths to match your server.

```
    getent group opendkim >/dev/null || sudo groupadd -r opendkim
    getent passwd opendkim >/dev/null || sudo useradd -r -g opendkim \
        -d /var/spool/opendkim -s /sbin/nologin \
        -c "OpenDKIM Milter" opendkim

    sudo install -d -m 0750 -o opendkim -g opendkim /var/spool/opendkim
    sudo install -d -m 0755 -o root -g opendkim /etc/opendkim
    if [ -f /etc/opendkim.conf ]; then
        sudo cp -a /etc/opendkim.conf "/etc/opendkim.conf.bak.$(date +%F-%H%M%S)"
    fi

    sudo tee /etc/opendkim/TrustedHosts >/dev/null <<'EOF'
    127.0.0.1
    ::1
    localhost
    mail.example.com
    EOF

    sudo tee /etc/opendkim.conf >/dev/null <<'EOF'
    Syslog yes
    UMask 007
    Mode v
    Socket inet:8891@localhost
    UserID opendkim
    TemporaryDirectory /var/spool/opendkim
    Canonicalization relaxed/simple
    AuthservID mail.example.com
    AlwaysAddARHeader yes
    InternalHosts /etc/opendkim/TrustedHosts
    EOF
    sudo chown root:opendkim /etc/opendkim.conf
    sudo chmod 0640 /etc/opendkim.conf

    sudo tee /etc/systemd/system/opendkim.service >/dev/null <<'EOF'
    [Unit]
    Description=OpenDKIM milter
    After=network.target nss-lookup.target syslog.target

    [Service]
    Type=simple
    ExecStart=/usr/sbin/opendkim -f -x /etc/opendkim.conf
    Restart=on-failure

    [Install]
    WantedBy=multi-user.target
    EOF

    sudo cp -a /etc/opendmarc.conf "/etc/opendmarc.conf.bak.$(date +%F-%H%M%S)"
    sudo grep -nE '^AuthservID' /etc/opendmarc.conf || true
    sudo sed -i '/^AuthservID[[:space:]]/d' /etc/opendmarc.conf
    echo 'AuthservID mail.example.com' | sudo tee -a /etc/opendmarc.conf >/dev/null
    sudo grep -nE '^AuthservID' /etc/opendmarc.conf
    sudo systemctl daemon-reload
    sudo systemctl enable --now opendkim
    sudo systemctl restart opendmarc
    sudo systemctl status opendkim --no-pager
    sudo ss -lntp | grep -E ':8891|:8893'
```

Use `sudo` for the `grep` commands because `/etc/opendmarc.conf` may be
readable only by root.  The commands delete all existing `AuthservID` lines
and append one line, so the final `grep` shows a single `AuthservID` setting.
This avoids duplicate lines when OpenDMARC already has an `AuthservID` value.

OpenDKIM 2.11.0 rejects `AddAllSignatureResults` as an unrecognized parameter.
Do not add it unless your installed version documents it.  If OpenDKIM exits
with status 78, read the error in the service log.  For example:

```
    sudo journalctl -u opendkim -n 40 -l --no-pager
```

Wait until OpenDKIM is active and listening on its socket before you add it to
Sendmail.  If you use a local socket instead of `inet:8891@localhost`, use the
same socket in Sendmail and check for that socket instead of port 8891.  Do not
add OpenDKIM to Sendmail while it is stopped, because Sendmail cannot connect to
the milter.

### Add OpenDKIM and OpenDMARC to Sendmail

Back up `sendmail.mc`.  Add the OpenDKIM milter before OpenDMARC, and add the
OpenDMARC milter before the first `MAILER` line if it is not already there.
Then rebuild `sendmail.cf` and restart Sendmail.  Use your system's Sendmail
configuration path if it is not `/etc/mail`.  The commands below are an example
for Sendmail on Amazon Linux 2:

```
    sudo cp -a /etc/mail/sendmail.mc "/etc/mail/sendmail.mc.bak.$(date +%F-%H%M%S)"
    sudo perl -0777 -pi -e 'if (!/INPUT_MAIL_FILTER\(.opendkim/) { if (/^INPUT_MAIL_FILTER\(.opendmarc/m) { s/^INPUT_MAIL_FILTER\(.opendmarc/INPUT_MAIL_FILTER(\x60opendkim\x27, \x60S=inet:8891\@localhost\x27)dnl\nINPUT_MAIL_FILTER(\x60opendmarc/m } else { s/^MAILER\(/INPUT_MAIL_FILTER(\x60opendkim\x27, \x60S=inet:8891\@localhost\x27)dnl\nMAILER(/m } }' /etc/mail/sendmail.mc
    sudo perl -0777 -pi -e 'if (!/INPUT_MAIL_FILTER\(.opendmarc/) { s/^MAILER\(/INPUT_MAIL_FILTER(\x60opendmarc\x27, \x60S=inet:8893\@localhost\x27)dnl\nMAILER(/m }' /etc/mail/sendmail.mc
    grep -n -E 'INPUT_MAIL_FILTER.*(opendkim|opendmarc)' /etc/mail/sendmail.mc
    sudo make -C /etc/mail
    grep -iE 'opendkim|opendmarc' /etc/mail/sendmail.cf
    sudo systemctl restart sendmail
    sudo systemctl status sendmail --no-pager
```

The OpenDKIM line must come before the OpenDMARC line.  OpenDKIM supplies
DKIM results through the `Authentication-Results` header.  Use the same
socket in the `INPUT_MAIL_FILTER` line as in OpenDKIM's `Socket` setting.  If
your system rebuilds Sendmail with a different command, use that command instead
of `make -C /etc/mail`.

### Check DKIM Results

OpenDKIM adds an `Authentication-Results` header before OpenDMARC reads it.
A signed message from an external sender should show a result such as
`dkim=pass` in the mail log or in the received message header.  For example:

```
    grep -E 'Authentication-Results' /var/log/maillog | tail -20
```

The log path depends on your system.  Some OpenDKIM packages log only the
header insertion; the message header is also a useful place to check.

`dkim=none` means OpenDKIM ran but found no signature.  OpenDMARC normally
stores no signature row for that message.  Only messages that arrive after
OpenDKIM starts and have a DKIM signature produce rows in `signatures`.
Messages imported before OpenDKIM was configured keep their old results.

After new external mail arrives, run the importer and check the DKIM results
stored in SQLite:

```perl
    sudo perl -MDBI -e '
    my $dbh = DBI->connect("dbi:SQLite:dbname=/var/lib/dmarc-reporter/dmarc.sqlite", "", "", { RaiseError => 1, PrintError => 0 });
    my ($m) = $dbh->selectrow_array("SELECT COUNT(*) FROM messages");
    my ($s) = $dbh->selectrow_array("SELECT COUNT(*) FROM signatures");
    print "messages=$m signatures=$s\n";
    my %name = (0=>"pass", 2=>"fail", 3=>"neutral", 4=>"temperror", 5=>"permerror", 6=>"none", 7=>"fail", 8=>"policy", 9=>"permerror", 10=>"pass", 12=>"fail");
    my $rows = $dbh->selectall_arrayref("SELECT result, COUNT(*) FROM signatures GROUP BY result");
    for my $r (@$rows) {
            my $code = defined($r->[0]) ? $r->[0] : "null";
            my $label = defined($r->[0]) ? ($name{$r->[0]} // "code $r->[0]") : "none";
            print "dkim=$label ($code): " . $r->[1] . "\n";
    }
    '
```

A result of `pass` (code 0) means DKIM verification succeeded.  If
`signatures` is 0, or every stored result is `none`, OpenDMARC has not stored
a DKIM result yet.  Check that a new signed message arrived after OpenDKIM was
started, that OpenDKIM is active and listening on its socket, and that its
Sendmail filter line comes before OpenDMARC.  Check the OpenDKIM and OpenDMARC
logs and the `Authentication-Results` header.  If the header says
`dkim=none`, the test message had no DKIM signature; send a fresh message from
an external provider that signs its mail, such as Gmail.

### Deploy Mail-DMARC-Reporter

Build the distribution archive on your workstation and copy it to the mail
host.  Replace `user`, `mail.example.com`, the archive name and the version
if they differ.

```
    cd /path/to/Mail-DMARC-Reporter
    perl Makefile.PL
    make dist
    scp Mail-DMARC-Reporter-0.001.tar.gz user@mail.example.com:/tmp/
```

On the mail host, install it with the Perl that will run the cron jobs.  The
example uses the system Perl 5.16.3 on Amazon Linux 2.  Set `PERL` to the full
path of the Perl that has the modules from the dependency step:

```
    PERL=$(command -v perl)
    # or, for example: PERL=/opt/perl/bin/perl
    cd /tmp
    tar xzf Mail-DMARC-Reporter-0.001.tar.gz
    cd Mail-DMARC-Reporter-0.001

    $PERL Makefile.PL
    make
    make test
    sudo make install

    BIN_DIR=$($PERL -MConfig -e 'print $Config{installscript}')
    $PERL -MMail::DMARC::Reporter -e 'print "$Mail::DMARC::Reporter::VERSION\n"'
```

Create the cron jobs and test the commands.  Change `ORG_NAME`,
`DMARC_EMAIL`, `DMARC_FROM`, `HISTORY` and `DB` if your values differ.
Use an address that exists and can receive mail for both addresses; this
example uses `dmarc@example.com`.

```
    BIN_DIR=$($PERL -MConfig -e 'print $Config{installscript}')
    HISTORY=/var/spool/opendmarc/history.dat
    DB=/var/lib/dmarc-reporter/dmarc.sqlite
    ORG_NAME='Example Receiver'
    DMARC_EMAIL='dmarc@example.com'
    DMARC_FROM='dmarc-noreply@example.com'

    sudo tee /etc/cron.d/dmarc-reporter >/dev/null <<EOF
    SHELL=/bin/sh
    PATH=/usr/local/bin:/usr/bin:/bin
    CRON_TZ=UTC
    */10 * * * * root $PERL $BIN_DIR/dmarc-import-history --history $HISTORY --db $DB
    15 0 * * * root $PERL $BIN_DIR/dmarc-send-reports --db $DB --org-name '$ORG_NAME' --email '$DMARC_EMAIL' --from '$DMARC_FROM'
    EOF
    sudo chmod 0644 /etc/cron.d/dmarc-reporter

    sudo $PERL $BIN_DIR/dmarc-import-history \
        --history "$HISTORY" \
        --db "$DB"

    sudo $PERL $BIN_DIR/dmarc-send-reports --dry-run \
        --db "$DB" \
        --org-name "$ORG_NAME" \
        --email "$DMARC_EMAIL" \
        --from "$DMARC_FROM"
```

The cron job imports history every 10 minutes.  It sends reports at 00:15 UTC
for the previous UTC day.  The history file can be empty until OpenDMARC
processes mail with a DMARC record.  The database path must be writable by the
account that runs cron.  The cron file location and layout differ on some
systems; use the cron configuration for your system.

## Methods

Every method leaves `$_`, `$!`, `$?` and any running `alarm` as it found
them, and leaves `$@` alone unless it dies.

### New

Opens or creates the database.

#### Purpose

Make an object that imports history and sends reports.

#### Arguments

`db` is the SQLite database file.  It is required, must be a string or an
object that stringifies to one, and must not contain a semicolon or a NUL byte.  `:memory:` gives a temporary database.

The arguments may be given as a list of names and values or as a hash
reference, and `db` may also be given by itself.

`resolver` is optional.  It is the object used for DNS queries, by default a
new [Net::DNS::Resolver](https://metacpan.org/pod/Net%3A%3ADNS%3A%3AResolver).  It must have the `send` and `errorstring` methods.

Settings are also read through [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure), from configuration files
(one may be named with `config_file`) and from environment variables such as
`Mail__DMARC__Reporter__db`.  **A setting found there replaces the argument
given to `new`.**  They are read only when at least one argument is given, if
only an empty hash reference.

#### Returns

A `Mail::DMARC::Reporter` object.

#### Side Effects

Creates the database file and any missing tables and columns.

#### Example

```perl
    my $reporter = Mail::DMARC::Reporter->new(db => '/var/lib/dmarc-reporter/dmarc.sqlite');
    my $temporary = Mail::DMARC::Reporter->new(':memory:');
```

#### Api Specification

##### Input

```perl
    {
            db => { type => 'string', min => 1 },
            resolver => { type => 'object', can => [ 'send', 'errorstring' ], optional => 1 },
    }
```

##### Output

```perl
    { type => 'object', isa => 'Mail::DMARC::Reporter' }
```

#### Messages

```perl
    Message                          Meaning                  Resolution
    Usage: ...::new(db => $val)      No arguments at all      Pass db
    db is required                   db is empty              Pass db
    db must be a file name           Reference, glob or NUL   Pass a string
    db must not contain a semicolon  DBI would split it       Rename the file
```

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on, as are those from [Object::Configure](https://metacpan.org/pod/Object%3A%3AConfigure),
such as for a `config_file` that does not exist.

### Import\_History

Reads new records from an OpenDMARC history file.

#### Purpose

Store each message once.

#### Arguments

The path of the history file, as the only argument.  It must be a regular file
or the null device.

#### Returns

The number of message records imported, which may be 0.  Unknown history keys
are ignored.  Records without a valid `From:` domain, source address, receipt
time or job identifier are ignored.  A record still being written is left for
the next call.

#### Side Effects

Takes a shared lock on the history file and, unless the database is in memory,
an exclusive lock on `db.import.lock`.  Stores the messages and the position
reached.  On any error nothing is stored.

#### Example

```perl
    my $count = $reporter->import_history('/var/spool/opendmarc/history.dat');
    print "Imported $count\n";
```

#### Api Specification

##### Input

```perl
    { path => { type => 'string', min => 1 } }
```

##### Output

```perl
    { type => 'integer', min => 0 }
```

#### Messages

```
    Message                     Meaning                        Resolution
    history path is required    No path was given              Pass the path
    Cannot open PATH: REASON    Unreadable, or a directory     Check the path
    Cannot open PATH: not a regular file
                                A device or pipe               Use a regular file
    Cannot lock PATH: REASON    A lock was refused             Check the filesystem
    Cannot open lock file PATH: REASON
                                db.import.lock is unusable     Check permissions
    Cannot seek PATH: REASON    Not a seekable file            Use a regular file
    Cannot read PATH: REASON    Reading back failed            Check the file
    Cannot import history       A failure with no description  Check the database
```

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on.

#### Formal Specification

```
    Import ≙ [ ΔDatabase; path? : PATH; count! : ℕ |
            let new == complete(unread(path?)) •
                    messages' = messages ⁀ valid(new) ∧ count! = #(valid(new)) ]
```

### Pending\_Reports

Lists reports that have not been delivered.

#### Purpose

Show what the next run will retry.

#### Arguments

None.

#### Returns

A list of hash references, one for each report with status `pending` or
`failed`, oldest first.  Each has the columns of the `reports` table.  In
scalar context it returns the number of them.

#### Side Effects

None.

#### Example

```perl
    foreach my $report ($reporter->pending_reports()) {
            print "$report->{domain}: $report->{status}\n";
    }
```

#### Api Specification

##### Input

```
    {}
```

##### Output

```perl
    { type => 'arrayref', element_type => 'hashref' }
```

The schema describes the returned list collected into an array.

#### Messages

None of its own.  Errors from [DBI](https://metacpan.org/pod/DBI) are passed on.

#### Formal Specification

```
    Pending ≙ [ ΞDatabase; rows! : seq Report |
            ran rows! = { r : reports | r.status ∈ {pending, failed} } ∧
            ∀ i, j : dom rows! | i < j • (rows! i).id < (rows! j).id ]
```

### Send\_Reports

Retries undelivered reports, then builds and sends reports for one UTC day.

#### Purpose

Deliver each message's result to its domain owner once.

#### Arguments

A list of name and value pairs.  The text values must be strings, or objects
that stringify.  An email address must be printable ASCII.

- `org_name`

    The organization name put in `report_metadata`.  Required.

- `email`

    The reporting contact put in `report_metadata`.  Required, and must be a
    valid email address.

- `from`

    The envelope sender and `From:` address of the report email.  Defaults to
    `email`.  Must be a valid email address.

- `date`

    The UTC day to report, as `YYYY-MM-DD`.  The default is yesterday in UTC.

- `sendmail`

    The sendmail program.  Default `/usr/sbin/sendmail`.

- `dry_run`

    If true, build the reports and return them in `previews` without sending or
    changing the database.  Pending and failed reports are not retried in a dry
    run.

#### Returns

A hash reference of four array references:

- `sent`

    Each item has `domain`, `report_id` and `recipients`.  A new report also
    has `message_count`.  A retried report has `retried` set to 1.

- `failed`

    Each item has `domain` and `error`, and `report_id` if a report was built.
    A domain whose external address could not be checked has none; run its date
    again once DNS works.

- `skipped`

    Each item has `domain` and `reason`.  The reason is one of
    `no mailto rua in DMARC record`, `external rua address not authorized` or
    `report size exceeds all rua size limits`.

- `previews`

    The reports of a dry run.  Each has `domain`, `report_id`, `recipients`,
    `filename`, `message_count` and the XML text in `xml`.

#### Side Effects

Unless `dry_run` is set: takes an exclusive lock on `db.send.lock` (not for
`:memory:`), runs `sendmail` once for each recipient, and records reports and
their status.  A retry is sent only to recipients not already reached.  Makes
DNS queries for external reporting addresses, also in a dry run.

#### Example

```perl
    my $result = $reporter->send_reports(
            org_name => 'Example Receiver',
            email => 'dmarc@receiver.example',
            date => '2026-12-28',
    );
    warn "$_->{domain}: $_->{error}\n" foreach @{$result->{failed}};
```

#### Api Specification

##### Input

```perl
    {
            org_name => { type => 'string', min => 1 },
            email => { type => 'string', min => 3 },
            from => { type => 'string', min => 3, optional => 1 },
            date => { type => 'string', matches => qr/\A\d{4}-\d\d-\d\d\z/, optional => 1 },
            sendmail => { type => 'string', min => 1, optional => 1 },
            dry_run => { type => 'boolean', optional => 1 },
    }
```

##### Output

```perl
    { type => 'hashref' }
```

#### Messages

These are thrown:

```
    Message                             Meaning                 Resolution
    NAME is required                    org_name, email, from   Pass a value
                                        or sendmail is empty
    NAME must be a string               The same four are a     Pass a string
                                        reference or glob
    NAME contains a control character   The same four           Remove it
    email is not a valid address: X     Bad contact address     Correct it
    from is not a valid address: X      Bad sender address      Correct it
    date must be YYYY-MM-DD: X          Wrong format            Correct it
    Invalid date: X                     No such day             Correct it
    Cannot open lock file PATH: REASON  db.send.lock unusable   Check permissions
    Cannot lock PATH: REASON            Lock refused            Check the filesystem
    Cannot compress report: REASON      gzip failed             Check memory
    Cannot store report                 A failure with no       Check the database
                                        description
```

These are returned as the `error` of a `failed` item:

```
    Error                                   Meaning               Resolution
    Report has no ID                        Damaged report row    Remove the row
    Report has no content                   Damaged report row    Remove the row
    Report has no recipients                Damaged report row    Remove the row
    Invalid recipient: X                    Damaged report row    Remove the row
    Report has an invalid header value      Damaged report row    Remove the row
    Cannot run PATH: REASON                 sendmail not started  Check sendmail
    sendmail failed                         sendmail was killed   Check mail logs
    sendmail failed with status N           sendmail refused it   Check mail logs
    DNS lookup of NAME failed: REASON; run again with date D
                                            Temporary DNS error   Run that date again
```

Errors from [DBI](https://metacpan.org/pod/DBI) are passed on.

#### Formal Specification

```
    Send ≙ [ ΔDatabase; date? : DATE; dry? : 𝔹; result! : Result |
            let U == { m : messages | day(m) = date? ∧ m ∉ ⋃ ran covered } •
                    (dry? ⇒ reports' = reports ∧ result!.sent = ⟨⟩) ∧
                    (∀ d : policy⦇U⦈ • d ∈ domains(result!.sent ⁀ result!.failed
                            ⁀ result!.skipped ⁀ result!.previews)) ]
```

#### Pseudocode

```
    check the arguments
    unless dry run: lock, then retry each pending or failed report
    for each policy domain with unreported messages that day
            keep the rua addresses that may receive its reports
            if DNS could not say, list it as failed and record nothing
            else if no address is left, skip it
            else build the report and drop addresses whose limit is too small
            if none is left, skip it
            else if dry run, preview it, else store it and send it
```

## Database

The SQLite database has these tables:

- `import_state`

    The path, inode and byte offset last read from each history file.

- `messages`

    One row per imported message, with the fields from the OpenDMARC history file.

- `signatures`

    One row per DKIM signature listed in the history file.

- `reports`

    One row per generated report, including the gzip-compressed XML as base64 and
    the delivery status.

- `report_messages`

    The messages included in each report, so that a message is never reported
    twice.

## Code Mappings

OpenDMARC stores numeric result codes in its history file.  This module maps
them to the values that RFC 7489 allows in a report:

- DKIM and SPF alignment

    `4` is `pass`; everything else is `fail`.

- Disposition

    `0` and `1` are `reject`, `4` is `quarantine`, and everything else is
    `none`.

- SPF authentication result

    `0` pass, `2` softfail, `3` neutral, `4` temperror, `5` permerror,
    `6` none, `7` fail, `8` fail, `9` permerror, `10` pass, `12` fail;
    anything else is `none`.

- DKIM authentication result

    `0` pass, `2` fail, `3` neutral, `4` temperror, `5` permerror,
    `6` none, `7` fail, `8` policy, `9` permerror, `10` pass, `12` fail;
    anything else is `none`.

The `p` value is mapped to `none`, `quarantine` or `reject`.  An
unspecified `sp` uses `p`, and unspecified `adkim` and `aspf` use `r`.
A missing or out-of-range `pct` is reported as `100`.

## Limitations

- There is no public suffix list, so an address at a parent or sibling of the
policy domain is treated as external.  A report to it is sent only if it
publishes the RFC 7489 section 7.1 record.  Addresses are checked when a report
is built, not when a failed report is retried.
- Each run reports one UTC day.  Messages from a day that was missed, or imported
after its report was built, are reported only if that day is run again with
`date`.
- The published policy, the reporting addresses, and whether a domain is skipped
all come from the newest message of the day.
- Lines that are still unread when the history file is rotated are lost.  A file
named by two different paths is imported twice.
- Nothing is ever deleted from the database, and a failed report is retried on
every run with no limit.
- An error while storing one domain's report stops the run, so later domains are
not processed.
- There is no time limit on `sendmail`.  If it never finishes, neither does the
run, and later runs wait for the send lock.
- Percent-encoded characters in `rua` addresses are not decoded.
- `org_name` must be a character string.  A string of UTF-8 bytes is encoded a
second time.

## COMPARISON WITH Mail::DMARC

[Mail::DMARC](https://metacpan.org/pod/Mail::DMARC) is a larger DMARC
package.  It validates messages, stores and parses aggregate reports, and
sends reports.  Its report module is
[Mail::DMARC::Report](https://metacpan.org/pod/Mail::DMARC::Report).  It
stores data in SQLite, MySQL or PostgreSQL.  It needs Perl
5.36 or later and many CPAN modules for full reporting, such as
`DBD::SQLite`, `XML::LibXML` and `Email::Sender::Simple`.  It does not
include a Sendmail milter.  You must call it from another filter or milter.

This module does only the reporting side.  It reads the history file from the
OpenDMARC milter and sends aggregate reports through the local Sendmail.  It
needs Perl 5.16 or later, DBI, DBD::SQLite and Net::DNS.  It does not check DMARC or DKIM,
parse received reports or use a database server.  OpenDMARC needs a DKIM
filter such as OpenDKIM; the INSTALLATION section shows how to install and
configure both filters.  It stores data in a local SQLite file.

Use `Mail::DMARC` if you want validation and reporting in one package, or if
you do not use OpenDMARC.  Use this module if OpenDMARC already checks your
mail and you only need aggregate reports.

## See Also

- [Configure an Object at Runtime](https://metacpan.org/pod/Object%3A%3AConfigure)
- [Test Dashboard](https://nigelhorne.github.io/Mail-DMARC-Reporter/coverage/)
- [Mail-Send-DKIM](https://metacpan.org/pod/Mail-Send-DKIM)
- [Log-Dispatch-Email-DKIM](https://metacpan.org/pod/Log-Dispatch-Email-DKIM)

[Mail::DMARC](https://metacpan.org/pod/Mail::DMARC),
[Mail::DMARC::Report](https://metacpan.org/pod/Mail::DMARC::Report),
[OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
RFC 7489, `dmarc-import-history`, `dmarc-send-reports`.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Formal Specification

### New

```
    New ≙ [ db? : PATH; self! : Reporter |
            db? ≠ ⟨⟩ ∧ ';' ∉ ran db? ∧ self!.db = db? ∧ tables ⊆ schema(db?) ]
```

## Licence

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.
