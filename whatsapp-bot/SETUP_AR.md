# إعداد بوت واتساب بخدمة Baileys

> **تنبيه:** Baileys مكتبة غير رسمية تتصل بواجهة WhatsApp Web. قد يتغير الاتصال أو يُسجّل خروج الجهاز أو يُقيّد الحساب. استخدم رقمًا مخصصًا وراجع شروط WhatsApp؛ للرسائل الإنتاجية المهمة استخدم WhatsApp Business Platform الرسمي. لا تضمن خطط الاستضافة المجانية تشغيلًا دائمًا، وقد تمنع إبقاء الخدمة مستيقظة بطلبات مراقبة متكررة.

## المتطلبات

- Node.js 22 أو أحدث. Baileys 6.7.22 يتطلب Node 20 على الأقل؛ تم اختيار Node 22+ لتجنب الاعتماد على إصدار Node قديم.
- مشروع Supabase مع تطبيق migrations في `supabase/migrations/` بالترتيب، بما فيها إنشاء جدول `whatsapp_sessions`.
- استضافة Node/Docker تسمح باتصالات WebSocket صادرة وتعرض HTTPS. شغّل نسخة واحدة من البوت لتجنب سباق تحديثات الجلسة.
- رقم WhatsApp مخصص ومصرح باستخدامه.

## الربط السحابي السريع

1. **إنشاء جدول الجلسة:** افتح مشروع Supabase ثم **SQL Editor > New query**. انسخ محتوى `supabase/migrations/20261201090000_create_whatsapp_bot_sessions.sql` من نسخة المشروع وشغّله مرة واحدة. ينشئ جدولًا يحفظ الحالة المشفرة ويمنع وصول `anon` و`authenticated`. لا تعاود تشغيله إذا كان الجدول موجودًا.
2. **نشر البوت:** أنشئ خدمة Docker من مجلد `whatsapp-bot/` باستخدام `Dockerfile`، أو خدمة Node 22+، وأضف متغيرات البيئة بأسمائها من `.env.example` في مدير أسرار الاستضافة. لا ترفع `.env` أو مفاتيح فعلية إلى المستودع.
3. **مسح QR:** افتح سجلات الخدمة الخاصة. عندما تظهر `qr_ready` امسح QR من **WhatsApp > الأجهزة المرتبطة > ربط جهاز** على هاتف المتجر المخصص. لا تشارك صورة QR أو السجلات التي تعرضه.
4. **ربط Edge Function:** في **Supabase > Edge Functions > Secrets** أضف `WHATSAPP_BOT_URL` (أصل HTTPS) و`WHATSAPP_BOT_API_KEY` (نفس سر `BOT_API_KEY` في الاستضافة)، ثم انشر `notify-order`. يلزم أيضًا ضبط `STORE_ORIGIN`. إذا لم تضبط رابط البوت، يمكن للدالة استخدام UltraMsg عند توفر `ULTRAMSG_TOKEN`؛ أما فشل البوت بعد ضبط رابطه فيُسجل كفشل ولا يرسل نسخة احتياطية قد تسبب تكرارًا.
5. **الطلب التجريبي:** بعد ظهور `connected` في `/health`، أنشئ طلبًا منخفض المخاطر برقم واتساب آخر مصرح به، غير رقم البوت. تحقق من `accepted: true` ثم من وصول الرسالة وحالة ACK؛ القبول وحده لا يثبت التسليم.

عند مشاركة نتيجة الاختبار، احجب رقم الهاتف بالكامل ورقم الطلب وأي مفاتيح أو رموز QR. لا تضع أسرارًا في المحادثة أو صور الشاشة.

## إعداد الأسرار

أنشئ قيمتين عشوائيتين جديدتين محليًا، ولا ترسلهما في المحادثة أو تضعهما في Git:

```powershell
node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
```

الأولى مفتاح `BOT_API_KEY` (يمكن استخدامها كذلك كقيمة `WHATSAPP_BOT_API_KEY` في أسرار Supabase). الثانية `SESSION_ENCRYPTION_KEY`، ويجب أن تكون 64 خانة hexadecimal. احتفظ بنسخة آمنة منها؛ فقدانها يمنع فك تشفير جلسة WhatsApp المحفوظة.

انسخ `.env.example` إلى `.env` للتشغيل المحلي، واملأ:

- `PORT`: منفذ HTTP، افتراضيًا `3000`.
- `SHOW_WHATSAPP_QR`: اضبطه على `true` لعرض QR في سجلات الاستضافة الخاصة عند الربط الأول.
- `BOT_API_KEY`: سر طويل عشوائي.
- `SUPABASE_URL`: عنوان مشروع Supabase.
- `SUPABASE_SERVICE_ROLE_KEY`: مفتاح الخدمة، للخادم فقط.
- `SESSION_ENCRYPTION_KEY`: مفتاح التشفير أعلاه.

لا ترفع `.env` أو `auth_info_baileys/`. لا تضع `SUPABASE_SERVICE_ROLE_KEY` في المتصفح أو سجلات الاستضافة.

## التشغيل المحلي

من PowerShell:

```powershell
Set-Location .\whatsapp-bot
npm install
Copy-Item .env.example .env
npm test
node --check .\index.js
npm start
```

أكمل قيم `.env` قبل التشغيل. سكربت `start-bot.ps1` يخفي QR في الطرفية المحلية؛ في الاستضافة اضبط `SHOW_WHATSAPP_QR=true` واعرض السجلات الخاصة فقط عند الربط الأول. امسح QR من WhatsApp على الهاتف عبر **الأجهزة المرتبطة > ربط جهاز**. تعامل مع QR كسِر دخول: لا تنشره ولا تشاركه. بعد نجاح الربط، تُحفظ بيانات الجلسة مشفرة في Supabase، مع نسخة محلية مشفرة ضمن مجلد مستبعد من Git.

إذا تعذر الوصول إلى Supabase أو كان سجل الجلسة تالفًا، يتوقف بدء الخدمة بخطأ واضح بدل إنشاء جلسة جديدة بصمت. النسخة المحلية fallback فقط عند عدم وجود صف جلسة في Supabase. لا تغيّر `SESSION_ENCRYPTION_KEY` بعد الربط.

## النشر السحابي

انشر `whatsapp-bot/` كخدمة Docker، واجعل مجلدها جذر البناء. يتوفر `Dockerfile` ويستمع التطبيق على `0.0.0.0:$PORT`. أضف متغيرات `.env.example` كـ **secrets/environment variables** في لوحة الاستضافة، لا كملفات ضمن الصورة.

بعد التشغيل:

1. افتح `/health` على عنوان الخدمة. يجب أن يعيد `ok: true` وحالة WhatsApp مثل `connecting` أو `qr_ready` أو `connected`.
2. عند `qr_ready`، اعرض سجلات الخدمة الخاصة وامسح QR من الهاتف المخصص. لا تترك سجلات QR متاحة للعامة.
3. أضف أسرار Supabase Edge Function:
   - `WHATSAPP_BOT_URL`: أصل HTTPS للخدمة دون `/send-welcome`، مثل `https://bot.example.com`.
   - `WHATSAPP_BOT_API_KEY`: نفس قيمة `BOT_API_KEY` دون مسافات أو علامات اقتباس إضافية.
4. انشر `notify-order` بعد تطبيق migrations. وجود `WHATSAPP_BOT_URL` يجعل الدالة تستخدم البوت فقط؛ عند غياب الرابط تستخدم UltraMsg إذا كان `ULTRAMSG_TOKEN` مضبوطًا. لا يحدث fallback تلقائي إلى UltraMsg عند فشل البوت، تفاديًا لتكرار الرسالة.
5. اختبر بطلب منخفض المخاطر ورقم واتساب آخر مصرح به. الاستجابة `accepted` تعني أن الخدمة قبلت الإرسال، ولا تضمن وصول الرسالة أو علامة ACK.

يمكن مراقبة `/health`، لكن لا تستخدم خدمة ping لتجاوز حدود النوم أو الخطة المجانية؛ اتبع شروط مزود الاستضافة واختر خطة تضمن التشغيل إذا كان التوافر 24/7 مطلوبًا.

## واجهات HTTP

- `GET /` و`GET /health`: حالة الخدمة والاتصال دون إظهار رقم الهاتف أو أسرار الجلسة.
- `POST /send-welcome`: يتطلب `x-api-key` ويستقبل `name`, `phone`, `order_id`, `total`, و`items`. يرفض رقم الهاتف المرتبط بالبوت نفسه، وينتظر ثانيتين قبل الإرسال.

استجابة القبول:

```json
{ "ok": true, "accepted": true, "messageId": "..." }
```

لا تسجل أجسام الطلبات أو أرقام العملاء. خزّن بيانات دخول الاستضافة وSupabase في مدير الأسرار الخاص بالمزود، ودوّر `BOT_API_KEY` فور الاشتباه بكشفه.
