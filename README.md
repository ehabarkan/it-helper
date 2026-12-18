# IT Helper by Techvers

**⬇️ [Download IT.Helper.bat (latest version)](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.bat)**
&nbsp;·&nbsp; **⬇️ [تحميل IT.Helper.bat (آخر إصدار)](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.bat)**
&nbsp;·&nbsp; [All releases / كل الإصدارات](https://github.com/ehabarkan/it-helper/releases)

A helpdesk toolkit for Windows 10 and 11 with a simple graphical interface in **English and Arabic**.
87 everyday IT support tools in one file: printers, network, system repair, user accounts,
software installs, security, remote desktop, backups, hardware checks and reports.

أداة دعم فني لويندوز 10 و 11 بواجهة رسومية بسيطة **بالعربي والإنجليزي**.
87 أداة يحتاجها فني الدعم يوميًا في ملف واحد: الطابعات، الشبكة، إصلاح النظام، حسابات المستخدمين،
تثبيت البرامج، الحماية، سطح المكتب البعيد، النسخ الاحتياطي، فحص العتاد والتقارير.

---

## Download and run / التحميل والتشغيل

1. Download **[IT.Helper.bat](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.bat)** from the latest release (it downloads directly).
2. Double-click it and accept the Administrator prompt.

No installation is needed. It works on any Windows 10 / 11 PC, so you can carry it on a USB stick.

1. حمّل الملف **[IT.Helper.bat](https://github.com/ehabarkan/it-helper/releases/latest/download/IT.Helper.bat)** من آخر إصدار (ينزل مباشرة).
2. افتحه بدبل كليك ووافق على طلب صلاحيات المسؤول.

لا يحتاج تثبيت، ويعمل على أي جهاز ويندوز 10 أو 11، فتستطيع حمله على فلاشة.

> If Windows SmartScreen warns about the file, click **More info > Run anyway**. The file is plain text: you can open it in a text editor to see exactly what it does.
>
> إذا ظهر تحذير SmartScreen اضغط **مزيد من المعلومات > التشغيل على أي حال**. الملف نصي، وتستطيع فتحه بمحرر نصوص لترى كل ما يفعله.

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
| `ITHelper.bat` | The single file to run. A batch launcher with the PowerShell GUI inside it. / الملف الواحد للتشغيل. |
| `ITHelper.ps1` | The source code. Edit this one. / الكود المصدري، عدّل هذا الملف. |
| `Build-SingleFile.ps1` | Rebuilds `ITHelper.bat` from `ITHelper.ps1`. / يعيد بناء `ITHelper.bat` من `ITHelper.ps1`. |

After changing `ITHelper.ps1`, rebuild the single file:

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-SingleFile.ps1
```

Check that every page builds, without opening the window or running any tool:

```powershell
.\ITHelper.bat /selftest
```

> Do not edit and save `ITHelper.bat` in Notepad: if a BOM is added at the start, the batch part stops working.
>
> لا تعدّل `ITHelper.bat` وتحفظه بالـ Notepad: إذا أُضيف BOM في أول الملف يتوقف عن العمل.

---

## Requirements / المتطلبات

- Windows 10 or 11 with Windows PowerShell 5.1 (built in).
- Administrator rights.
- Internet for the software installer (winget) and DISM.

---

Made by **Techvers**.
