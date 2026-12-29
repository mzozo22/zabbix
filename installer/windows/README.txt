Netwatch Agent
==============

The Netwatch Agent is built from the Zabbix agent 2 source code,
version 8.0.1, with branding and packaging changes made by Netwatch.

Zabbix agent 2 is Copyright (C) 2001-2026 Zabbix SIA and is distributed under
the GNU Affero General Public License, version 3 (AGPLv3). The full licence text
is in LICENSES\AGPL-3.0.txt.

In accordance with the AGPLv3, the complete corresponding source code for this
build - the upstream 8.0.1 release plus the exact patches applied by Netwatch -
is available on request; see source-offer.txt.

Modifications made by Netwatch (summary):
  * Product, service, event-log-source and file-version-info strings changed
    from "Zabbix ..." to "Netwatch Agent".
  * Executable renamed to Netwatch_agent.exe; default configuration file
    renamed to netwatch_agent2.conf; plugin include directory renamed to
    netwatch_agent2.d.
  * Help output links changed to https://docs.netwatch.ai (documentation) and
    support@netwatch.ai (support and bug reports).
  * Application icon replaced.
  * MSI installer authored by Netwatch (not derived from Zabbix packaging).

No warranty is provided, to the extent permitted by law.

Third-party components bundled in the executable retain their own licences
(OpenSSL, Eclipse Paho MQTT, go-modbus and others); their notices are shown by
running:  Netwatch_agent.exe -V
