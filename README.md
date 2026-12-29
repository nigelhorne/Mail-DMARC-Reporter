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
it starts again from the beginning.  A trailing line without a newline is left
for the next run.  A message record is imported only when it has a valid
`From:` domain, source address and receipt time; messages for domains with no
DMARC record are normally never written by OpenDMARC.

Reports cover one UTC day.  The day starts at 00:00:00 UTC and ends at the next
00:00:00 UTC.  By default the day is yesterday in UTC.  Only messages that have
not been used in an earlier report are selected.  Messages are grouped into
records by source address, disposition, DKIM and SPF alignment, `header_from`,
`envelope_from`, SPF result and DKIM signature results.  Each record has a
`count` of how many messages are in the group.

Only domains with a `mailto:` address in the `rua` tag of their DMARC record
get a report.  The size suffix that may follow a reporting address, such as
`!10m`, sets the maximum size of the report email.  The units `k`, `m`,
`g` and `t` are powers of two; without a unit the number is bytes.  The
limit applies to the complete email message, including headers and base64
encoding.  A recipient whose limit is smaller than the report email is not
used.  If no recipient can accept the report, the domain is recorded as
`skipped` so its messages are not selected again.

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

These instructions are for Amazon Linux 2 with Sendmail and the system Perl
5.16.3 on `mail.bandsman.co.uk`.  Run them as a user with `sudo` access.
Change the reporting organization name, email address and sender address if
your values differ.

### Install OpenDMARC 1.4.1.1

Install the build tools, then build and install OpenDMARC from the 1.4.1.1
release tag:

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
`v1.4.1`; this tag is still the 1.4.1.1 merge-fix release.

### Install the Perl SQLite Dependencies

`mail.bandsman.co.uk` uses the Amazon Linux 2 system Perl 5.16.3.  The
`perl-DBI` and `perl-DBD-SQLite` RPMs are built for this Perl and are already
installed on the host.

Use the `yum` packages when `perl` is the system Perl from RPM and the
package versions match that Perl.  Check this with:

```
    perl -MConfig -e 'print "$^X $Config{version} $Config{archname}\n"'
    rpm -qf "$(command -v perl)"
```

If the output shows `perl-5.16.3` from an RPM, install or check the modules
with:

```
    sudo yum install -y perl-DBI perl-DBD-SQLite
    perl -MDBI -MDBD::SQLite -e 'print "DBI $DBI::VERSION, DBD::SQLite $DBD::SQLite::VERSION\n"'
```

Use `cpanm` when `perl` is not the system Perl RPM, or when it is a different
Perl such as one installed from source or perlbrew.  A `yum` module built for
another Perl version will not load.  Install for that Perl with:

```
    PERL=/path/to/perl
    $PERL -MConfig -e 'print "perl=$^X version=$Config{version} script_dir=$Config{installscript}\n"'
    curl -fsSL https://cpanmin.us -o /tmp/cpanm
    sudo $PERL /tmp/cpanm DBI DBD::SQLite
    $PERL -MDBI -MDBD::SQLite -e 'print "DBI $DBI::VERSION, DBD::SQLite $DBD::SQLite::VERSION\n"'
```

If `$PERL` is a perlbrew Perl owned by your login user, omit `sudo` for
`cpanm` and `make install`.

### Configure OpenDMARC

Create the OpenDMARC user, directories, history file, configuration file and
systemd service:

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
    AuthservID HOSTNAME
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

### Add OpenDMARC to Sendmail

Back up `sendmail.mc`, add the OpenDMARC milter before the first `MAILER`
line, rebuild `sendmail.cf` and restart Sendmail:

```
    sudo cp -a /etc/mail/sendmail.mc "/etc/mail/sendmail.mc.bak.$(date +%F-%H%M%S)"
    sudo perl -0777 -pi -e 'if (!/INPUT_MAIL_FILTER\(.opendmarc/) { s/^MAILER\(/INPUT_MAIL_FILTER(\x60opendmarc\x27, \x60S=inet:8893\@localhost\x27)dnl\nMAILER(/m }' /etc/mail/sendmail.mc
    grep -n 'INPUT_MAIL_FILTER' /etc/mail/sendmail.mc
    sudo make -C /etc/mail
    sudo systemctl restart sendmail
    sudo systemctl status sendmail --no-pager
```

The OpenDMARC line must come after the DKIM filter line.  OpenDMARC needs a
DKIM milter, such as OpenDKIM, to supply DKIM results.  Without one, reports
have no DKIM results.

### Deploy Mail-DMARC-Reporter

On your workstation, build the distribution archive and copy it to the mail
host:

```
    cd /home/njh/src/njh/Mail-DMARC-Reporter
    perl Makefile.PL
    make dist
    scp Mail-DMARC-Reporter-0.001.tar.gz ec2-user@mail.bandsman.co.uk:/tmp/
```

Replace `ec2-user` with your SSH user if it is different.

On `mail.bandsman.co.uk`, install it for the system Perl 5.16.3:

```
    PERL=$(command -v perl)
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
`DMARC_EMAIL` and `DMARC_FROM` if your real values differ.  Use an address
that exists and can receive mail for both addresses; this example uses
`alerts@bandsman.co.uk`.

```
    BIN_DIR=$($PERL -MConfig -e 'print $Config{installscript}')
    ORG_NAME='Bandsman'
    DMARC_EMAIL='alerts@bandsman.co.uk'
    DMARC_FROM='alerts@bandsman.co.uk'

    sudo tee /etc/cron.d/dmarc-reporter >/dev/null <<EOF
    SHELL=/bin/sh
    PATH=/usr/local/bin:/usr/bin:/bin
    CRON_TZ=UTC
    */10 * * * * root $PERL $BIN_DIR/dmarc-import-history --history /var/spool/opendmarc/history.dat --db /var/lib/dmarc-reporter/dmarc.sqlite
    15 0 * * * root $PERL $BIN_DIR/dmarc-send-reports --db /var/lib/dmarc-reporter/dmarc.sqlite --org-name '$ORG_NAME' --email '$DMARC_EMAIL' --from '$DMARC_FROM'
    EOF
    sudo chmod 0644 /etc/cron.d/dmarc-reporter

    sudo $PERL $BIN_DIR/dmarc-import-history \
        --history /var/spool/opendmarc/history.dat \
        --db /var/lib/dmarc-reporter/dmarc.sqlite

    sudo $PERL $BIN_DIR/dmarc-send-reports --dry-run \
        --db /var/lib/dmarc-reporter/dmarc.sqlite \
        --org-name "$ORG_NAME" \
        --email "$DMARC_EMAIL" \
        --from "$DMARC_FROM"
```

The cron job imports history every 10 minutes.  It sends reports at 00:15 UTC
for the previous UTC day.  The history file can be empty until OpenDMARC
processes mail with a DMARC record.

## Methods

### New

```perl
    my $reporter = Mail::DMARC::Reporter->new(db => $path);
```

Opens or creates the SQLite database at `$path`, creates the tables if they
do not exist, and returns the object.  `db` is required.  `:memory:` is
accepted for a temporary database.

### Import\_History

```perl
    my $count = $reporter->import_history($path);
```

Reads new records from the OpenDMARC history file at `$path` and stores them.
Returns the number of message records imported.  Unknown history keys are
ignored.  Records without a valid `From:` domain, source address, receipt
time or job identifier are ignored.  The file is read under a shared lock.

### Pending\_Reports

```perl
    my @reports = $reporter->pending_reports();
```

Returns the rows for reports with status `pending` or `failed`, oldest
first.  Each row is a hash reference with the columns of the `reports` table.

### Send\_Reports

```perl
    my $result = $reporter->send_reports(%args);
```

Retries pending and failed reports, then builds and sends reports for the
selected UTC day.  Returns a hash reference with these keys:

- `sent`

    Reports sent in this run, including retried reports.  Each item has `domain`,
    `report_id` and `recipients`, and `message_count` for a new report.

- `failed`

    Reports that could not be sent.  Each item has `domain`, `report_id` and
    `error`.

- `skipped`

    Domains with messages in the day but no usable `mailto:` reporting address,
    or no reporting address whose size limit accepts the report.  Each item has
    `domain` and `reason`.

- `previews`

    Reports generated by a dry run.  Each item has the report fields and the XML
    in `xml`.  A dry run sends nothing and writes nothing to the database.

The arguments are:

- `date`

    The UTC day to report, as `YYYY-MM-DD`.  The default is yesterday in UTC.

- `org_name`

    The organization name put in `report_metadata`.  Required.

- `email`

    The reporting contact put in `report_metadata`.  Required, and must be a
    valid email address.

- `from`

    The envelope sender and `From:` address of the report email.  Defaults to
    `email`.  Must be a valid email address.

- `sendmail`

    The sendmail program.  Default `/usr/sbin/sendmail`.

- `dry_run`

    If true, build the reports and return them in `previews` without sending or
    changing the database.  Pending and failed reports are not retried in a dry
    run.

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
needs Perl 5.16 or later, DBI and DBD::SQLite.  It does not check DMARC, parse
received reports or use a database server.  It stores data in a local SQLite
file.

Use `Mail::DMARC` if you want validation and reporting in one package, or if
you do not use OpenDMARC.  Use this module if OpenDMARC already checks your
mail and you only need aggregate reports.

## See Also

[Mail::DMARC](https://metacpan.org/pod/Mail::DMARC),
[Mail::DMARC::Report](https://metacpan.org/pod/Mail::DMARC::Report),
[OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
RFC 7489, `dmarc-import-history`, `dmarc-send-reports`.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Licence

Copyright 2026 Nigel Horne.

GNU General Public License, version 2, as in the `LICENSE` file.
