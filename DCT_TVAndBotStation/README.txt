DCT_TVAndBotStation - Infrastructure view and bot station search for DataCenter Tycoon
=======================================================================================

Infrastructure view
-------------------
- Agent Ops console: a new "Infrastructure" page under Cloud rental. It shows, live:
    power, cooling, water and network (used / available, how full), racks running or throttled,
    history graphs for the last 10 minutes, the busiest devices, problems (broken, needs service,
    overloaded, rack outages), and every machine with filters. Click a machine to see it in detail
    with the supply chain it hangs on, and "Go to it" to be moved next to it.
- The big wall TV: off by default (it shows the game's own screen). Ctrl+T goes through
    Off > Ops (the game's screen with a tab strip) > Infrastructure > Rotate (switches every 20 s).
    Up / Down while looking at the TV's Infrastructure view picks a device.

Find machines (bot stations)
----------------------------
Open a bot station or bot hub, go to its Machines tab: "Find machines" is at the top.
- Search by name, type or state: rack, filter, switch, broken, warning, outage, free, assigned...
- Only machines bots can work on are listed (racks, machines with consumables, generators), and
  none that another station already has.
- Add / Remove per machine, Previous / Next, and "Add all in range".

Settings
--------
Scripts\config.lua: the wall TV's starting mode and keys, and switches for Find machines and the
console page.

Good to know
------------
- Tested in single player.
- If the game ever closes while Find machines is being added to the window, the next start skips
  the step that was running (logged in ue4ss\UE4SS.log; listed in
  ue4ss\Mods\DCT_TVAndBotStation.botsearch.skip.txt - delete that file to try every step again).

Needs UE4SS 4.0. Install: see the README.txt next to the zips, or extract this folder into
AITycoon\Binaries\Win64\ue4ss\Mods.
