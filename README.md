# Dell G15 5530 Power Optimization

Power-saving configuration for the Dell G15 5530 with an Intel Core i5-13450HX.

> **WARNING:** THESE SCRIPTS REQUIRE ADMINISTRATOR PRIVILEGES. REVIEW THEM BEFORE RUNNING. DO NOT BLINDLY RUN RANDOM POWERSHELL SCRIPTS AS ADMINISTRATOR XD.

## Forenote

The main idea about this whole power saving stuff is to keep your CPU as close to true idle, nothing unnecessary running, no polling, hell I went as far as changing to UTC just to reduce once CPU compute to add time from UTC to my time zone. Essentially going nuclear on everything, ie, to lobotomize your PC. This really helped me to get better FPS while gaming by reducing CPU bottleneck (caused by interrupts and random bs spying on me) and, but most importantly, excellent thermals and battery life. Kinda sad that now I lost a room heater tho XD

This has been a journey a year long fighting Windows, Nvidia and Intel back and forth till I won (Windows updates still manage to derail my efforts so run the power battery and debloat after every update in the said order). So I wouldn't expect anyone just running the CTT/Raphire/my scripts to reach my level of effeciency. Always use a trusted LLM or maybe someone who knows what things do if you're stuck with what you're doing.

Running only the power optimization won't help you if there are background tasks (telemetry and other bs) who keep polling the CPU and keep it running at higher clockspeeds, so first I'd recomend disabling almost all non essential services and turning on airplane mode. If you're using BitLocker, disable it while running the CTT/Raphire, the benifits are little, it helps your SSD be safe by encrypting it if your laptop gets stolen but tbf as a student, the last thing I'd worried about is encrypting my NVMe when my laptop is missing (rip wallet). But disabling BitLocker might cause a bit of trouble in zipping huge files.

Also your first task on an Alienware PC is to remove AlienwareFX bloatware lmao. **Just running the debloat script of mine or CTT or Raphire won't be enough, you'll need to manually disable stuff from services.msc and task manager.**

I understand stuff is confusing so if you're interested but don't know where to start, this is a very tiny fraction of the tweaks I've done and will give you decent results but not something as good as mine, I'd strongly suggest you to get your hands dirty and get the feel of tweaking out your machine, you will most probably end up discovering something new that I haven't created. You can drop a message via [LinkedIn](https://www.linkedin.com/in/jonathan-go4th/) I'd probably reply a LinkedIn more likely. And **NO this is not a money extorting pyramid scheme**. Hell, I'd be glad someone made it this far through my yap session. If you made it this far, one more advice read every single documentation here. All of them were hand typed by me and I did use AI for formatting/grammar/spellings. It'll definitely add more context/knowledge on what you're working with.

PS. For those who say "Just use Linux bro", I tried using debloated CachyOS + LXQT (this had the best results) but the issue was it only went to as low as 11w on idle and higher power usage on a single firefox tab (about 40w) before I gave up. Unironically a Linux VM on my Windows takes 10.5w on idle and not a huge jump while working on it which gives me less reason as my only goal is to optimize power but also I'll need 2 system for my Lab classes. My possible reasoning why LXQT failed is probably because there's no way to disable Intel turbo boost on Linux which is a bummer.

## Layout

- **`Install.ps1`**: downloads, verifies and launches the latest stable release.
- **`Start-G15.cmd`**: double-click this to open the admin launcher. Choose **1** for read-only audit, **2** for full optimization (O&O → CTT → Raphire → Debloat → Power → Battery → Final), or **3** for quick optimization (Power → Battery → Final). Full mode offers an optional restart.
- **`O&O/`, `CTT/`, `Raphire/`**: pinned third-party utilities, saved configurations and their automated launch scripts for full mode.
- **`Power/`**: the daily low-power plan (`G15-Power-Optimization.ps1`) and the Windows "Best power efficiency" toggle (`Battery-Mode-Optimization.ps1`). Read [`Power/Power-Optimization-Guide.md`](https://github.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/blob/main/Power/Power-Optimization-Guide.md) for the reasoning behind every setting before you touch anything.
- **`Debloat/`**: read-only system audit and a reversible debloat script. Read [`Debloat/Debloat.md`](https://github.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/blob/main/Debloat/Debloat.md) before running it.
- **`Final/`**: final visual, AI-service and Storage Sense tweaks (`G15-PostDebloat-Final.ps1`) and a read-only checker.

## Run the optimization toolkit

Tested on Windows 11, Dell G15 5530 with an Intel Core i5-13450HX. Other configurations are untested.

### Method 1 — PowerShell (recommended)

Open Windows PowerShell 5.1 as Administrator and run:

```powershell
irm 'https://raw.githubusercontent.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/main/Install.ps1' | iex
```

Automatically downloads, verifies and launches the latest stable release. Review the script before running it.

### Method 2 — Manual download

Download the latest toolkit ZIP from [GitHub Releases](https://github.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/releases), extract it and double-click **`Start-G15.cmd`**.

### Method 3 — Run locally

If you've already downloaded or cloned the repository, double-click **`Start-G15.cmd`**.

Or start the same menu from **PowerShell as Administrator** in the extracted repository root:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Start-G15.ps1
```

### Available modes

- **1 — Audit dump**: read-only.
- **2 — Full optimization**: O&O → CTT → Raphire → Debloat → Power → Battery → Final; optional restart.
- **3 — Quick optimization**: Power → Battery → Final.
- **0 — Exit**.

Start with Audit. Full optimization requires an Internet connection.

### Recovery

From the toolkit directory, run PowerShell as Administrator:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Start-G15.ps1 -Recovery
```

Supports restoration of Power and Precision Debloat settings. Other stages have separate recovery procedures.

**WARNING:** Full optimization is aggressive. It can disable BitLocker, remove applications and their data, disable Windows features and prevent uninstalling existing Windows updates. Back up your system before proceeding. Not every change is reversible.

## Measured power draw (r14, battery) without the mouse

### Battery (DC)

| Workload | Average | Minimum | Conditions | Date |
|---|---:|---:|---|---|
| Idle / PDF reading | 3.3–3.4 W | 3.086 W | Offline, 0% brightness | Dec 2026 |
| PDF reading (overall) | 2.8 W | — | Offline, 0% brightness | — |

### Plugged in (AC)

The next 3 are AC only benchmarks, will be lower on battery, I haven't tested it out yet.

| Workload | Average | Minimum | Conditions | Date |
|---|---:|---:|---|---|
| Google Meet | 13.5 W | — | Helium, 100% brightness | — |
| YouTube 1080p fullscreen | 8.5–8.6 W | 8.3 W | 100% brightness | Dec 2026 |
| YouTube background play + PDF reading | 5.9–6 W | — | Helium browser | — |

For the best battery experience, remove the mouse. Using one can push power usage up to 8-9w while navigating. Stick to keyboard navigation. See [`Power/Power-Optimization-Guide.md`](https://github.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/blob/main/Power/Power-Optimization-Guide.md) for the full breakdown of settings and measurement conditions.

## Status

The power configuration is considered final. It's not going to be updated further, this is the absolute best result achievable on this hardware, and there's no more headroom to optimize. If you want to change something anyway, run HWiNFO tests first and measure before and after; don't tweak based on theory alone, "1 test worth a 1000 theory aah". Windows and Intel is weird.

Well that was a lie, 23 Dec 2026. "The bare minimum for anyone to use" has been officially achieved, In this journey, I was satisfied with the overall results I observed over multiple tasks I do on my pc. I got better thermals and better battery life ie., lower power usage on AC and DC across all the tasks I do over the day. If you in any case, want more performance, you can set the CPU EPP to 0 giving you the full responsiveness but I personally do not recomend you switching the maximum CPU util from 99 to 100, the turbo boost isn't worth it. You can also go from passive cooling to active (for the fans) and change the CPU thermal throttle limit to 100c if you have previously limited it in the bios, mines at 85c.

Moving forward, I'll add more benchmarks for the power usage. I don't feel there's anything truly left to besides making the UI better than a powershell input (although I like the philosopy of it). Now what you should do is, which I recomend is, do the quick optimization once a week and full optimization everytime you hit a windows update or once a month. That said, thank you for this wonderful journey togther traveller.

## Debloat

See [`Debloat/Debloat.md`](https://github.com/Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat/blob/main/Debloat/Debloat.md) for the audit and debloat scripts.

## License

Licensed under the [MIT License](LICENSE).

Feel free to use, modify and redistribute this project.
Just give credit where it's due.

Originally developed by [Jonathan Goforth](https://github.com/Jonathan-Go4th).