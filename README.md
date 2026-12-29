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
`!10m`, is stripped.  A domain with no usable `mailto:` address is recorded
as `skipped` so its messages are not selected again.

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

    Domains with messages in the day but no usable `mailto:` reporting address.
    Each item has `domain` and `reason`.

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

## See Also

[OpenDMARC](https://github.com/trusteddomainproject/OpenDMARC),
RFC 7489, `dmarc-import-history`, `dmarc-send-reports`.

## Author

Nigel Horne, `<njh at nigelhorne.com>`

## Licence

Copyright 2026 Nigel Horne.

GNU General Public License, version 2, as in the `LICENSE` file.
# Mail-DMARC-Reporter
