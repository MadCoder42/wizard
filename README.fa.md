<div dir="rtl" align="center">

# Vasl Wizard

**ابزار خط فرمان تعاملی، مستقل و چندپلتفرمه برای نصب و بروزرسانی پنل وصل روی Cloudflare Workers و Cloudflare Pages**

**[English](README.md)** · **[فارسی](README.fa.md)**

</div>

---

<div dir="rtl">

**Vasl Wizard** یک پروژه کاملاً مستقل و بدون نیاز به وابستگی خارجی است که به شما اجازه می‌دهد [پنل وصل (Vasl Panel)](https://github.com/MadCoder42/VaslPanel) را مستقیماً از بخش GitHub Releases روی **Cloudflare Workers** یا **Cloudflare Pages** نصب یا بروزرسانی کنید، بدون نیاز به کلون یا بیلد دستی مخزن اصلی.

- **ویندوز (PowerShell 5.1 و PowerShell 7+):** `install.ps1`
- **لینوکس و مک (Bash):** `install.sh`

---

## ویژگی‌های کلیدی

- **تشخیص خودکار نشست کلادفلر:** ابتدا وضعیت `wrangler whoami` را بررسی می‌کند و نشست فعال فعلی را استفاده می‌کند (با منوی انتخاب اکانت در صورت وجود چند حساب و تنظیم `CLOUDFLARE_ACCOUNT_ID`). در غیر این صورت می‌توانید از طریق مرورگر (`wrangler login`) یا **API Token** (`CLOUDFLARE_API_TOKEN`) وارد شوید.
- **عملیات کامل نصب و بروزرسانی:**
  1. **Install** ← زیرمنوی **Worker** و **Pages**
  2. **Update** ← زیرمنوی **Worker** *(با حفظ کامل `PANEL_KV` و متغیرهای محیطی از طریق `--keep-vars`)* و **Pages** *(بدون بازنویسی تنظیمات KV و متغیرهای داشبورد)*
  3. **تغییر یا ورود مجدد به حساب Cloudflare**
- **پیکربندی خودکار:** ساخت یا اتصال خودکار فضای `PANEL_KV`، تنظیم `compatibility_date = "2025-01-15"` و فعال‌سازی فلگ `nodejs_compat`.
- **نام‌گذاری خنثی و امن (OpSec):** اگر در مرحله انتخاب نام پروژه یا ساب‌دامنه فقط کلید **Enter** را بزنید، یک نام سه‌بخشی کاملاً خنثی (مانند `amber-brook-4821`) و نام KV خنثی (`<project>-store`) تولید می‌شود، بدون هیچ‌گونه کلمه حساس (`vasl`، `panel`، `proxy`، `vpn`، `tunnel` یا `xray`).
- **مسیر دلخواه پنل (`PANEL_PATH`):** هنگام نصب می‌توانید مسیر اختصاصی پنل را وارد کنید (یا برای پیش‌فرض `panel` کلید **Enter** بزنید). در پایان، لینک کامل پنل (`https://<host>/<panelPath>`) نمایش داده می‌شود.
- **بررسی اصالت فایل و پاک‌سازی تضمینی:** فایل‌های `worker.js` یا `pages.zip` را از GitHub Releases دانلود کرده، هش آن‌ها را با `SHA256SUMS.txt` تطبیق می‌دهد (در صورت مغایرت عملیات فوراً متوقف می‌شود)، فایل‌ها را در پوشه موقت سیستم‌عامل استخراج می‌کند و **پاک‌سازی کامل پوشه موقت را حتی در صورت بروز خطا یا زدن `Ctrl+C` تضمین می‌کند** (`try/finally` در PowerShell و `trap EXIT INT TERM` در Bash).

---

## پیش‌نیازها

- **Node.js نسخه ۱۸ یا بالاتر** (شامل `npm` و `npx`). اگر `wrangler` به‌صورت سراسری نصب نباشد، ویزارد به‌طور خودکار از `npx --yes wrangler` استفاده می‌کند.
- **ویندوز:** Windows PowerShell 5.1 (پیش‌فرض در ویندوز ۱۰/۱۱) یا PowerShell 7+.
- **لینوکس / مک:** `bash`، `curl` (یا `wget`)، `unzip` (یا `python3`) و `sha256sum` (لینوکس) / `shasum` (مک). **بدون نیاز به `jq`** (تجزیه JSON با `node` انجام می‌شود).

---

## راهنمای اجرا

### ویندوز (PowerShell)

</div>

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

<div dir="rtl">

اجرا با تعیین نسخه دلخواه:

</div>

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Version "v1.0.0"
```

<div dir="rtl">

### لینوکس و مک (Terminal)

</div>

```bash
chmod +x ./install.sh
./install.sh
```

<div dir="rtl">

اجرا با تعیین نسخه دلخواه:

</div>

```bash
./install.sh --version "v1.0.0"
```

<div dir="rtl">

> **نکته کاراکترهای پایان خط:** فایل `.gitattributes` پایان خط Unix LF (`\n`) را برای فایل‌های `*.sh` تضمین می‌کند تا هنگام Checkout روی ویندوز، اجرای اسکریپت Bash دچار خطا نشود.

---

## فلگ‌های خط فرمان

| کاربرد | PowerShell (`install.ps1`) | Bash (`install.sh`) | پیش‌فرض |
| --- | --- | --- | --- |
| تگ نسخه برای استقرار (`latest` یا مثلاً `v1.1.0`) | `-Version <tag>` | `--version <tag>` | `latest` |
| غیرفعال کردن انیمیشن بنر شروع | `-NoAnimation` | `--no-animation` | خاموش (انیمیشن در ترمینال تعاملی) |
| نمایش راهنما و خروج | `-Help` | `-h`، `--help` |، |

---

## روش‌های احراز هویت Cloudflare

در ابتدای اجرا، وضعیت `wrangler whoami` بررسی می‌شود:

1. **استفاده از نشست فعلی (پیشنهادی):** اگر قبلاً با Wrangler وارد شده باشید، حساب شما به‌صورت خودکار شناسایی می‌شود و در صورت وجود چند اکانت می‌توانید یکی را انتخاب کنید (`CLOUDFLARE_ACCOUNT_ID`).
2. **ورود با مرورگر (`wrangler login`):** صفحه رسمی OAuth کلادفلر را در مرورگر باز می‌کند.
3. **ورود با API Token (`CLOUDFLARE_API_TOKEN`):** مناسب سرورهای بدون رابط گرافیکی و نشست‌های SSH (نیازمند دسترسی ویرایش Workers Scripts، Workers KV Storage و Cloudflare Pages به همراه Account ID اختیاری).

---

## امنیت و پاک‌سازی فایل‌های موقت

- **تأیید هش SHA-256:** در صورت وجود فایل `SHA256SUMS.txt` در Release، هش محلی فایل دانلودشده محاسبه شده (`Get-FileHash` در ویندوز و `sha256sum` / `shasum -a 256` در لینوکس و مک) و در صورت عدم تطابق، استقرار متوقف می‌شود.
- **ایزوله‌سازی فایل‌های موقت:** فایل‌های Release و `wrangler.toml` موقت صرفاً داخل یک پوشه تصادفی در مسیر temp سیستم‌عامل (`%TEMP%\vw-*` در ویندوز و `${TMPDIR:-/tmp}/vw.*` در لینوکس/مک) ایجاد شده و پس از اتمام، خطا یا `Ctrl+C` به‌طور خودکار حذف می‌شوند.
- **بروزرسانی بدون حذف تنظیمات:** هنگام بروزرسانی Worker فلگ `--keep-vars` ارسال و `PANEL_KV` فعلی حفظ می‌شود؛ در Pages نیز تنظیمات KV و متغیرهای داشبورد دست‌نخورده باقی می‌مانند.

---

## اجرای تست‌های خودکار

این پروژه **هیچ وابستگی npm ندارد** و از اجراکننده داخلی `node --test` استفاده می‌کند (نیازی به `npm install` نیست):

</div>

```bash
npm test
```

<div dir="rtl">

مجموعه تست (`tests/wizard-scripts.test.mjs`) موارد زیر را بررسی می‌کند:
- تحلیل AST اسکریپت PowerShell بدون خطای سینتکس (`Parser::ParseFile`) و تست اجرای `-Help -NoAnimation` در ویندوز
- پایان خط خالص LF (بدون `\r`)، خط آغازین `#!/usr/bin/env bash`، حالت سخت‌گیرانه `set -euo pipefail` و بررسی سینتکس `bash -n`
- کنترل‌های مشترک امنیت، پاکی لیست واژه‌های خنثی OpSec، بررسی `SHA256SUMS.txt`، تنظیم `PANEL_KV` و `nodejs_compat` و `2025-01-15`، استفاده از `--keep-vars` و پاک‌سازی تضمینی پوشه موقت در هر دو اسکریپت

</div>
