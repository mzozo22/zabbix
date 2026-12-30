Netwatch Agent
==============

  Product:        Netwatch Agent
  Version:        8.0.1
  Released:       December 2026
  Publisher:      NETWATCH.AI
  Runs on:        64-bit Windows 10, Windows Server 2016 or later
  Documentation:  https://docs.netwatch.ai
  Support:        support@netwatch.ai

The Netwatch Agent monitors this computer and reports to your Netwatch proxy
or server. It runs in the background as the Windows service "Netwatch Agent".

Files
-----
  Netwatch_agent.exe       The agent
  netwatch_agent2.conf     The settings
  netwatch_agent2.d        Extra settings for plugins
  defaults                 Original copies of the settings files
  LICENSES                 Licence and notices

Changing the settings
---------------------
Edit netwatch_agent2.conf as administrator, then restart the service. In
Command Prompt, as administrator:

  net stop "Netwatch Agent" && net start "Netwatch Agent"

Licence
-------
GNU Affero General Public License, version 3. See the LICENSES folder.
