<img src="assets/logo-256.png" width="96" align="right" alt="logo">

# IT Helper by Techvers

**⬇️ [Download IT.Helper.exe (latest version)](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.exe)**
&nbsp;·&nbsp; **⬇️ [تحميل IT.Helper.exe (آخر إصدار)](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.exe)**
&nbsp;·&nbsp; [All releases / كل الإصدارات](https://github.com/ehabarkan/it-helper/releases)

A helpdesk toolkit for Windows 10 and 11 with a simple graphical interface in **English and Arabic**.
87 everyday IT support tools in one file: printers, network, system repair, user accounts,
software installs, security, remote desktop, backups, hardware checks and reports.

أداة دعم فني لويندوز 10 و 11 بواجهة رسومية بسيطة **بالعربي والإنجليزي**.
87 أداة يحتاجها فني الدعم يوميًا في ملف واحد: الطابعات، الشبكة، إصلاح النظام، حسابات المستخدمين،
تثبيت البرامج، الحماية، سطح المكتب البعيد، النسخ الاحتياطي، فحص العتاد والتقارير.

---

## Download and run / التحميل والتشغيل

1. Download **[IT.Helper.exe](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.exe)** from the latest release (it downloads directly).
2. Double-click it and accept the Administrator prompt.

No installation is needed. It works on any Windows 10 / 11 PC, so you can carry it on a USB stick.

1. حمّل الملف **[IT.Helper.exe](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.exe)** من آخر إصدار (ينزل مباشرة).
2. افتحه بدبل كليك ووافق على طلب صلاحيات المسؤول.

لا يحتاج تثبيت، ويعمل على أي جهاز ويندوز 10 أو 11، فتستطيع حمله على فلاشة.

> The file is not code-signed yet, so Windows SmartScreen may warn about it: click **More info > Run anyway**.
>
> الملف غير موقّع رقميًا بعد، فقد يظهر تحذير SmartScreen: اضغط **مزيد من المعلومات > التشغيل على أي حال**.

---

## Features / المميزات

| Section | Tools |
|---|---|
| Dashboard | PC name, user, Windows, model, serial number, CPU, RAM, disk, IP, uptime + quick actions |
| Printers | Full printer fix, clear queue, add IP ports in bulk, force delete, backup / restore, default printer, test page |
| Network | Fast parallel network scan (IP, MAC, name), network reset, saved WiFi passwords, DNS, trace route, open ports, map drives |
| System | SFC, DISM, temp cleanup, Windows Update cache reset, CHKDSK, gpupdate, time sync, restart Explorer |
| User Accounts | Create, delete, enable, disable users, change passwords, manage administrators |
| Software | Install programs with winget using checkboxes, update all programs |
| Security | Defender status and scans, firewall on / off, block or unblock a program |
| Remote | Enable / disable Remote Desktop, firewall rule, sessions, Remote Assistance |
| Backup | Back up user folders to USB, restore points |
| Hardware | Full hardware info, devices with driver problems, disk health (SMART, temperature, wear) |
| Reports | Full HTML helpdesk report, exports to TXT, activity log |

- Hover over any tool to see a simple explanation of what it does. / مرّر المؤشر فوق أي أداة ليظهر شرح بسيط لها.
- Search box that finds tools in both languages. / بحث يجد الأدوات باللغتين.
- Tools run in the background, so the window never freezes, with colored output you can copy or save. / الأدوات تعمل في الخلفية فلا تتجمد النافذة، والمخرجات ملونة وقابلة للنسخ والحفظ.
- Risky tools ask for confirmation first. / الأدوات الخطرة تطلب تأكيدًا أولًا.
- Works on Arabic and other Windows languages (uses SIDs and resource IDs, not English names). / يعمل على ويندوز العربي واللغات الأخرى.

---

## Files / الملفات

| File | What it is |
|---|---|
| `IT.Helper.exe` | The single file to run, with the logo icon. It asks for Administrator rights and runs the GUI, which is inside it. / الملف الواحد للتشغيل بأيقونة اللوكو. |
| `ITHelper.ps1` | The source code. Edit this one. / الكود المصدري، عدّل هذا الملف. |
| `launcher/` | The small C# program that becomes `IT.Helper.exe`. / البرنامج الصغير الذي يصبح `IT.Helper.exe`. |
| `Build-Exe.ps1` | Rebuilds `IT.Helper.exe` from `ITHelper.ps1` (needs the [.NET SDK](https://dotnet.microsoft.com/download)). / يعيد بناء `IT.Helper.exe`. |
| `IT.Helper.ico`, `assets/` | The logo and the app icon. / اللوكو وأيقونة البرنامج. |

After changing `ITHelper.ps1`, rebuild the exe:

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-Exe.ps1
```

Check that every page builds, without opening the window or running any tool (a box shows the result):

```powershell
.\IT.Helper.exe /selftest
```

---

## Requirements / المتطلبات

- Windows 10 or 11 with Windows PowerShell 5.1 (built in).
- Administrator rights.
- Internet for the software installer (winget) and DISM.

---

Made by **Techvers**.
