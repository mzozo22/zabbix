Netwatch Agent 8.0.1
====================

The Netwatch Agent monitors this computer and reports to your Netwatch proxy
or server. It runs in the background as the Windows service "Netwatch Agent".

Files
-----
  Netwatch_agent.exe       The agent
  netwatch_agent2.conf     The settings
  netwatch_agent2.d        Extra settings for plugins
  defaults                 Original copies of the settings files
  LICENSES                 Licence, notices and source code offer

Changing the settings
---------------------
Edit netwatch_agent2.conf as administrator, then restart the service:

  net stop "Netwatch Agent" && net start "Netwatch Agent"

(Run this in Command Prompt as administrator.)

Help
----
  Documentation:  https://docs.netwatch.ai
  Support:        support@netwatch.ai

Licence
-------
This program is open-source software under the GNU Affero General Public
License, version 3. The copyright notices, the list of changes and the source
code offer are in LICENSES\NOTICE.txt.
