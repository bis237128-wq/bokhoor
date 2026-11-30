# دليل إعداد البنية السحابية لنظام الطلبات

هذا دليل مختصر لربط المتجر، n8n، Supabase وUltraMsg دون وضع أي أسرار في Git.

## 1. تجهيز Hugging Face Spaces

1. أنشئ Docker Space جديداً واختر المستودع المحلي أو ارفع ملفات [deploy/huggingface/Dockerfile](/c:/Users/HP/Desktop/bokhoor/deploy/huggingface/Dockerfile) وملف README الخاص بـ Hugging Face.
2. في إعدادات Space، أضف القيم من [deploy/huggingface/huggingface.env.example](/c:/Users/HP/Desktop/bokhoor/deploy/huggingface/huggingface.env.example) كمتغيرات وSecrets.
3. اجعل بيانات PostgreSQL Supabase وعبارة SSL إعدادات سرية أو متغيرات محمية.
4. عيّن `N8N_HOST` و`WEBHOOK_URL` إلى اسم Space العام بدون تخمين أو إضافة مسار، مثال: `https://اسم-المساحة.hf.space/`.
5. استخدم قيمة عشوائية قوية وثابتة لـ `N8N_ENCRYPTION_KEY`، واحفظ نسخاً احتياطية آمنة منها.
6. أعد تشغيل Space وتحقق أن واجهة n8n تظهر عبر HTTPS.

## 2. استيراد سير عمل واتساب

1. افتح n8n وأنشئ حساب Owner ونشّط MFA إن كان متاحاً.
2. استورد [n8n-whatsapp-workflow.json](/c:/Users/HP/Desktop/bokhoor/n8n-whatsapp-workflow.json).
3. تأكد أن مسار الـ Webhook هو `bakhoor-order`، وبهذا يصبح الرابط الإنتاجي:

`https://اسم-المساحة.hf.space/webhook/bakhoor-order`

4. أنشئ اعتماد Header Auth باسم `Bakhoor Edge Function Authorization` واضبط Header Authorization بالقيمة `Bearer <N8N_WEBHOOK_TOKEN>`.
5. أنشئ اعتماد Custom Auth باسم `UltraMsg API Token`.
6. اختر الاعتمادات في عقدتي Webhook وUltraMsg، واحفظ سير العمل، ثم فعّله للنشر.
7. يبقى الانتظار بين استقبال الطلب والإرسال 10 ثوانٍ، والمهلة HTTP الموجهة إلى UltraMsg هي 30 ثانية.

## 3. إعداد UltraMsg

نقطة الإرسال المستخدمة هي:

`https://api.ultramsg.com/instance195765/messages/chat`

لا تضع توكن UltraMsg في JSON أو قاعدة البيانات أو Git. أنشئه فقط كاعتماد n8n.

التوقع أن تكون البيانات المرسلة كـ POST:

- `to`: رقم مصري بصيغة دولية `201XXXXXXXXX`
- `body`: نص تأكيد الطلب الناتج من عقدة التنسيق

## 4. إعداد أسرار Supabase

أضف الأسرار التالية من واجهة Supabase أو CLI:

- `STORE_ORIGIN`: أصل المتجر بصيغة HTTPS فقط، من دون مسار.
- `N8N_WEBHOOK_URL`: الرابط الكامل `/webhook/bakhoor-order`.
- `N8N_WEBHOOK_TOKEN`: نفس رمز Bearer الموجود في اعتماد n8n.
- لا تنقل `SUPABASE_SERVICE_ROLE_KEY` إلى المتصفح أو ملفات العميل.

من داخل مجلد المشروع:

```text
supabase db push
supabase functions deploy notify-order --no-verify-jwt
```

إذا كان نشر الدالة يحتاج JWT حسب إعدادات المشروع، احذف خيار `--no-verify-jwt` واستخدم الإعداد المناسب للأمان.

ضبط الأسرار بأمر Supabase CLI يتطلب Login مسبقاً ولا يجب تمرير أي سر مباشرة في سجل المحادثة أو Git.

## 5. الترتيب النهائي

1. طبّق migrations قبل نشر الدالة.
2. انشر `notify-order`.
3. تحقق أن n8n منشور ونشط على المسار `/webhook/bakhoor-order`.
4. نفّذ طلباً تجريبياً منخفض المخزون.
5. تأكد أن Edge Function حصلت على الطلب وأن n8n أرسل الطلب إلى UltraMsg.
6. تحقق من الرمز والحالة في جدول `whatsapp_notification_dispatches`.

الربط النهائي الذي تحتاجه UltraMsg هو:

`N8N_WEBHOOK_URL -> Edge Function -> n8n -> UltraMsg`
