# إشعارات الطلبات عبر Supabase وUltraMsg

المسار المعتمد الآن مباشر ولا يعتمد على Hugging Face أو n8n:

`المتجر -> Supabase Edge Function notify-order -> UltraMsg -> WhatsApp`

هذا يسمح بمعالجة الإشعارات دون تشغيل اللابتوب. يعتمد التوافر على Supabase وUltraMsg وحالة اتصال WhatsApp في UltraMsg.

## أسرار Supabase المطلوبة

في مشروع `zhppvfabbjffmjgsiaza`:

- `STORE_ORIGIN`: أصل HTTPS للمتجر فقط دون مسار أو query؛ تتحقق الدالة من تطابقه مع ترويسة `Origin`.
- `ULTRAMSG_TOKEN`: توكن UltraMsg للـ instance `195765`.
- `SUPABASE_URL` و`SUPABASE_SERVICE_ROLE_KEY`: أسرار بيئة Supabase القياسية التي تستخدمها الدالة للوصول إلى قاعدة البيانات. لا تنقل Service Role Key إلى المتصفح أو Git.
- `N8N_WEBHOOK_URL` و`N8N_WEBHOOK_TOKEN` لم يعودا مطلوبين لمسار الإشعار المباشر؛ الدالة لا تقرأهما.

أضف توكن UltraMsg من PowerShell بعد استبدال النص النائب بالتوكن الحقيقي، ولا تلصقه في Git أو المحادثة:

```powershell
& "$env:TEMP\bakhoor-supabase-cli\supabase.exe" secrets set `
  --project-ref zhppvfabbjffmjgsiaza `
  "ULTRAMSG_TOKEN=<ULTRAMSG-TOKEN>"
```

اضبط `STORE_ORIGIN` بالقيمة الصحيحة من إعدادات المتجر إن لم تكن موجودة أو إذا تغير نطاقه. لا تغيّرها إلى عنوان افتراضي.

## ما تفعله الدالة

1. تقبل `POST` و`OPTIONS` فقط وتتحقق من `STORE_ORIGIN`.
2. تقرأ `order_number` و`notification_token`، ثم تتحقق من الطلب الحديث والبيانات وعناصره ورقم الهاتف المصري.
3. تستدعي `claim_whatsapp_notification` مرة واحدة لتفادي التكرار ومراعاة حد الإرسال.
4. تبني رسالة تأكيد عربية تتضمن رقم الطلب والأصناف والكميات والإجمالي والعنوان. لا تسمح بنص يتجاوز حد UltraMsg البالغ 4096 حرفاً.
5. ترسل طلب `POST` بصيغة `application/x-www-form-urlencoded` إلى:

   `https://api.ultramsg.com/instance195765/messages/chat`

   الحقول هي `token` و`to` (رقم بصيغة دولية `201...`) و`body`.
6. تسجل `sent` عند قبول UltraMsg للرسالة، أو `failed` عند فشل الإرسال في جدول `whatsapp_notification_dispatches`.

## نشر الدالة والتحقق

ملف `supabase/config.toml` يربط CLI بهذا المشروع. من جذر المشروع، اربط المشروع (إذا لزم) وانشر الدالة:

```powershell
& "$env:TEMP\bakhoor-supabase-cli\supabase.exe" link --project-ref zhppvfabbjffmjgsiaza
& "$env:TEMP\bakhoor-supabase-cli\supabase.exe" functions deploy notify-order `
  --no-verify-jwt --use-api --yes --workdir .
```

ستعيد الدالة 503 حتى يضاف سر `ULTRAMSG_TOKEN`. بعدها تحقق عبر Supabase CLI من أن `notify-order` بحالة `ACTIVE` ومن وجود اسمي السر `STORE_ORIGIN` و`ULTRAMSG_TOKEN` دون عرض قيمهما. نفّذ بعدها طلباً تجريبياً منخفض المخاطر ورقم هاتف مصرحاً به، ثم تحقق من:

- ظهور الطلب في `orders` ورقم الطلب ومجموعه.
- انخفاض `products.stock_quantity` بالكمية المطلوبة.
- وجود حالة `sent` في `whatsapp_notification_dispatches`.
- وصول رسالة WhatsApp بالتفاصيل الصحيحة.

في لوحة UltraMsg، تحقق من أن Instance `195765` بحالة `connected`. إذا طلب إعادة ربط QR، أكمل المسح من هاتف المالك بنفسك. لا يمكن اختبار الوصول الفعلي للرسالة بمجرد نشر الدالة.

## وضع n8n وHugging Face السابق

يظل [n8n-whatsapp-workflow.json](./n8n-whatsapp-workflow.json) محفوظاً كمرجع أو لمسار بديل، لكنه ليس جزءاً من مسار الإشعارات المباشر ولا يحتاج إلى Production Webhook. لا حاجة لتشغيل Hugging Face Space أو n8n لهذا المسار. لا تحذف أسرار n8n القديمة قبل التأكد من عدم استخدامها في أي أتمتة أخرى.

لا تضع `ULTRAMSG_TOKEN` أو `SUPABASE_SERVICE_ROLE_KEY` في ملفات المشروع أو `.env.example` أو Git.
