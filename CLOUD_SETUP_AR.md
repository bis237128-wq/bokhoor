# إشعارات الطلبات عبر Supabase وWhatsApp

بعد حفظ الطلب ذريًا، تستدعي صفحة المتجر دالة `notify-order` على Supabase Edge. بعد بدء هذا الاستدعاء، يستمر الانتظار والإرسال في السحابة ولا يحتاجان إلى بقاء صفحة المتجر أو tunnel محلي مفتوحًا. عند ضبط `WHATSAPP_BOT_URL` ترسل الدالة إلى خدمة Baileys مستضافة؛ وإلا تستخدم UltraMsg:

`المتجر -> Supabase Edge Function notify-order -> Baileys أو UltraMsg -> WhatsApp`

لا يوجد Database Webhook على جدول الطلبات في migrations الحالية؛ يبدأ استدعاء Edge Function من checkout بعد نجاح `create_order`. تفاصيل الطلب التي يفتحها `wa.me` هي مسودة في واتساب موجهة للمتجر، وليست إرسالًا تلقائيًا. إغلاق نافذة تفاصيل واتساب لا يمنع إشعار العميل، لكن إغلاق صفحة المتجر قبل أن تبدأ استدعاء Edge Function لا يطلق إشعارًا بديلًا من قاعدة البيانات.

تعليمات إعداد خدمة Baileys ومخاطرها في [whatsapp-bot/SETUP_AR.md](./whatsapp-bot/SETUP_AR.md). الخدمة غير رسمية، وقد يؤدي استخدامها إلى تقييد حساب WhatsApp؛ كما أن خطط الاستضافة المجانية لا تضمن تشغيلًا دائمًا.

## أسرار Supabase المطلوبة

في مشروع `zhppvfabbjffmjgsiaza`:

- `STORE_ORIGIN`: أصل HTTPS للمتجر فقط دون مسار أو query؛ تتحقق الدالة من تطابقه مع ترويسة `Origin`.
- `SUPABASE_URL` و`SUPABASE_SERVICE_ROLE_KEY`: أسرار بيئة Supabase القياسية التي تستخدمها الدالة للوصول إلى قاعدة البيانات. لا تنقل Service Role Key إلى المتصفح أو Git.
- `WHATSAPP_BOT_URL` و`WHATSAPP_BOT_API_KEY`: عنوان الخدمة السحابية ومفتاح API الذي يطابق `BOT_API_KEY` في بيئة خدمة البوت. عند إعداد الرابط، لا تستخدم الدالة UltraMsg كـ fallback إذا فشل البوت؛ بل تسجل فشل الإرسال لتجنب رسائل مزدوجة.
- `ULTRAMSG_TOKEN`: مطلوب فقط إذا لم يُضبط `WHATSAPP_BOT_URL`، ويظل مسارًا احتياطيًا عند اختيار UltraMsg.
- `N8N_WEBHOOK_URL` و`N8N_WEBHOOK_TOKEN` لم يعودا مطلوبين لمسار الإشعار المباشر؛ الدالة لا تقرأهما.

أضف الأسرار من لوحة Supabase أو CLI موثوق، ولا تلصق قيمها في Git أو المحادثة. لا تضع `SUPABASE_SERVICE_ROLE_KEY` في المتصفح.

اضبط `STORE_ORIGIN` بالقيمة الصحيحة من إعدادات المتجر. لا تغيّرها إلى عنوان افتراضي.

## ما تفعله الدالة

1. تقبل `POST` و`OPTIONS` فقط وتتحقق من `STORE_ORIGIN`.
2. تقرأ `order_number` و`notification_token`، ثم تتحقق من الطلب الحديث والبيانات وعناصره ورقم الهاتف المصري.
3. تنتظر حتى مرور 15 ثانية على الأقل منذ تسجيل الطلب (`orders.created_at`) قبل حجز الإشعار، دون تأخير رمز التحقق أو تسجيل الطلب.
4. تستدعي `claim_whatsapp_notification` ذريًا لتفادي التكرار ومراعاة حد الإرسال.
5. إذا ضُبط `WHATSAPP_BOT_URL`، ترسل الاسم والهاتف ورقم الطلب والعناصر والإجمالي إلى خدمة Baileys المستضافة على `/send-welcome` باستخدام `x-api-key`. يقبل البوت الطلب بعد إرجاع `ok: true` و`accepted: true` ومعرّف رسالة.
6. إذا لم يُضبط رابط البوت، ترسل رسالة الترحيب المختصرة إلى UltraMsg.
7. تسجل `sent` عند قبول مزود الإرسال للرسالة، أو `failed` عند فشله في جدول `whatsapp_notification_dispatches`. حالة `sent` تعني قبول الطلب لدى المزود، وليست إثباتًا لوصول الرسالة أو علامة ACK.

## نشر الدالة والتحقق

ملف `supabase/config.toml` يربط CLI بهذا المشروع. من جذر المشروع، اربط المشروع (إذا لزم) وانشر الدالة:

```powershell
& "$env:TEMP\bakhoor-supabase-cli\supabase.exe" link --project-ref zhppvfabbjffmjgsiaza
& "$env:TEMP\bakhoor-supabase-cli\supabase.exe" functions deploy notify-order `
  --no-verify-jwt --use-api --yes --workdir .
```

طبّق migrations بالترتيب، بما فيها جدول `whatsapp_sessions`، قبل تشغيل البوت. عند استخدام Baileys أضف أسرار البوت والدالة كما هو موضح في دليل الإعداد. تحقق من أن `notify-order` بحالة `ACTIVE` ومن وجود أسماء الأسرار المطلوبة دون عرض قيمها. نفّذ طلبًا تجريبيًا منخفض المخاطر ورقم هاتف مصرحًا به، ثم تحقق من:

- ظهور الطلب في `orders` ورقم الطلب ومجموعه.
- انخفاض `products.stock_quantity` بالكمية المطلوبة.
- وجود حالة `sent` في `whatsapp_notification_dispatches`.
- استجابة `accepted: true` واسم مزود الإرسال.
- وصول رسالة WhatsApp إلى الرقم التجريبي، ثم راجع ACK في واجهة WhatsApp المناسبة.

لا يمكن التحقق من وصول الرسالة بمجرد نشر الدالة. اختبر رقمًا آخر مصرحًا به بدل رقم WhatsApp المرتبط بالخدمة.

## وضع n8n وHugging Face السابق

يظل [n8n-whatsapp-workflow.json](./n8n-whatsapp-workflow.json) محفوظاً كمرجع أو لمسار بديل، لكنه ليس جزءاً من مسار الإشعارات المباشر ولا يحتاج إلى Production Webhook. لا حاجة لتشغيل Hugging Face Space أو n8n لهذا المسار. لا تحذف أسرار n8n القديمة قبل التأكد من عدم استخدامها في أي أتمتة أخرى.

لا تضع `ULTRAMSG_TOKEN` أو `SUPABASE_SERVICE_ROLE_KEY` أو `BOT_API_KEY` أو `SESSION_ENCRYPTION_KEY` في Git. ملفات `.env.example` تحتوي أسماء ومتغيرات نائبة فقط.
