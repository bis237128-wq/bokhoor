# دليل إعداد البنية السحابية لنظام الطلبات

هذا دليل مختصر لربط المتجر، n8n، Supabase وUltraMsg دون وضع أي أسرار في Git.

## 1. تجهيز Hugging Face Spaces

1. أنشئ Docker Space. يجب أن يوجد `Dockerfile` و`README.md` ذي metadata في جذر مستودع Space؛ انسخ الملفين من [deploy/huggingface/](/c:/Users/HP/Desktop/bokhoor/deploy/huggingface) إلى جذر مستودع Space المنفصل، لأن Hugging Face لا يكتشف Dockerfile الموجود داخل مجلد فرعي تلقائياً.
2. في إعدادات Space، أضف القيم من [deploy/huggingface/huggingface.env.example](/c:/Users/HP/Desktop/bokhoor/deploy/huggingface/huggingface.env.example) كمتغيرات وSecrets.
3. اجعل `DB_POSTGRESDB_PASSWORD` و`N8N_ENCRYPTION_KEY` أسراراً، واستخدم endpoint PostgreSQL القابل للوصول من Space مع SSL. إذا تعذر الاتصال بالمضيف المباشر فاستخدم Session Pooler من Supabase، وليس Transaction Pooler.
4. عيّن `N8N_HOST` و`WEBHOOK_URL` إلى اسم Space العام بدون تخمين أو إضافة مسار، مثال: `https://اسم-المساحة.hf.space/`.
5. استخدم قيمة عشوائية قوية وثابتة لـ `N8N_ENCRYPTION_KEY`، واحفظ نسخاً احتياطية آمنة منها.
6. أعد تشغيل Space وتحقق أن واجهة n8n تظهر عبر HTTPS. قد تتوقف Spaces المجانية عند الخمول؛ تشغيل موثوق 24/7 يتطلب hardware/tier لا ينام، وHugging Face لا يقدم ضمان توافر على الخطة المجانية.

## 2. استيراد سير عمل واتساب

1. افتح n8n وأنشئ حساب Owner ونشّط MFA إن كان متاحاً.
2. استورد [n8n-whatsapp-workflow.json](/c:/Users/HP/Desktop/bokhoor/n8n-whatsapp-workflow.json).
3. الملف المستورد غير نشط عمداً لأن بيانات الاعتماد لا تُنقل معه. أعد إنشاء الاعتمادات السحابية واربطها بالعقد أولاً.
4. تأكد أن مسار الـ Webhook هو `bakhoor-order`. بعد تفعيل Workflow، افتح عقدة `Order Webhook` وانسخ **Production URL** (وليس Test URL). شكله:

`https://اسم-المساحة.hf.space/webhook/bakhoor-order`

5. أنشئ اعتماد Header Auth باسم `Bakhoor Edge Function Authorization` واضبط Header Authorization بالقيمة `Bearer <N8N_WEBHOOK_TOKEN>`.
6. أنشئ اعتماد Custom Auth باسم `UltraMsg API Token`.
7. اختر الاعتمادات في عقدتي Webhook وUltraMsg، واحفظ سير العمل، ثم فعّله للنشر.
8. يبقى الانتظار بين استقبال الطلب والإرسال 10 ثوانٍ، والمهلة HTTP الموجهة إلى UltraMsg هي 30 ثانية.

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

## 6. إعدادات Hugging Face بالتفصيل

بعد إنشاء Docker Space، أضف القيم التالية داخل **Settings > Variables and secrets**:

### متغيرات عامة

- `DB_TYPE=postgresdb`
- `DB_POSTGRESDB_HOST=<host PostgreSQL الظاهر في Supabase>`
- `DB_POSTGRESDB_PORT=5432`
- `DB_POSTGRESDB_DATABASE=<اسم قاعدة البيانات>`
- `DB_POSTGRESDB_USER=<مستخدم PostgreSQL>`
- `DB_POSTGRESDB_SSL_ENABLED=true`
- `DB_POSTGRESDB_SSL_REJECT_UNAUTHORIZED=true`
- `N8N_HOST=<اسم-المساحة.hf.space بدون https://>`
- `N8N_PORT=7860`
- `N8N_PROTOCOL=https`
- `N8N_PROXY_HOPS=1`
- `N8N_LISTEN_ADDRESS=0.0.0.0`
- `WEBHOOK_URL=https://<اسم-المساحة.hf.space>/`
- `N8N_EDITOR_BASE_URL=https://<اسم-المساحة.hf.space>/`
- `GENERIC_TIMEZONE=Africa/Cairo`
- `TZ=Africa/Cairo`
- `N8N_DIAGNOSTICS_ENABLED=false`
- `EXECUTIONS_DATA_SAVE_ON_SUCCESS=none`
- `EXECUTIONS_DATA_SAVE_ON_ERROR=none`
- `EXECUTIONS_DATA_PRUNE=true`
- `EXECUTIONS_DATA_MAX_AGE=168`

### Secrets

- `DB_POSTGRESDB_PASSWORD`: كلمة مرور PostgreSQL من Supabase.
- `N8N_ENCRYPTION_KEY`: مفتاح تشفير عشوائي ثابت وقوي، واحفظ نسخة احتياطية منه بشكل آمن.

لا تضع مفتاح تشفير n8n أو كلمة مرور PostgreSQL أو توكن UltraMsg في Git أو Dockerfile أو ملف `.env.example`.

## 7. الاعتمادات داخل n8n

1. افتح n8n من رابط Hugging Face HTTPS وأنشئ حساب Owner.
2. أنشئ اعتماداً من نوع **Header Auth** باسم `Bakhoor Edge Function Authorization`.
   - اسم الهيدر: `Authorization`
   - القيمة: `Bearer <N8N_WEBHOOK_TOKEN>`
   - يجب أن تطابق قيمة `N8N_WEBHOOK_TOKEN` الموجودة في أسرار Supabase تماماً.
3. أنشئ اعتماداً من نوع **Custom Auth** باسم `UltraMsg API Token`.
   - اضبط الاعتماد ليضيف حقل JSON باسم `token` مع توكن UltraMsg المُنشأ/المُدوّر حديثاً.
   - لا تضع قيمة التوكن في JSON أو الكود أو Supabase.
   - اربط الاعتماد بعقدة `Send WhatsApp via UltraMsg`.
4. افتح عقدة `Order Webhook` واربط اعتماد Header Auth بها.
5. تأكد أن عقدة التنسيق تطبع أرقاماً دولية بصيغة `201XXXXXXXXX`.
6. احفظ Workflow وفعّله ليظهر `Active`. تأكد أن عقدة UltraMsg تستخدم:
   - Method: `POST`
   - URL: `https://api.ultramsg.com/instance195765/messages/chat`
   - Body: form-urlencoded
   - `to` و`body`
   - Timeout: `30000`
7. افتح عقدة `Order Webhook` وانسخ **Production URL** فقط؛ لا تستخدم Test URL.

الرابط النهائي المتوقع بعد اختيار اسم المساحة هو:

`https://<HUGGINGFACE-SPACE>.hf.space/webhook/bakhoor-order`

أعد تشغيل/إعادة بناء Space بعد تغيير متغيرات البيئة، ولا تغيّر `N8N_ENCRYPTION_KEY` بعد إنشاء الاعتمادات.

## 8. أمر تحديث أسرار Supabase

بعد نسخ **Production URL** من عقدة `Order Webhook`، شغّل الأمر من PowerShell بعد استبدال القيم النائبة بين الأقواس بقيمك الفعلية. أبقِ كل `NAME=value` محاطاً بعلامات اقتباس؛ لا تلصق التوكن في المحادثة أو Git:

```powershell
supabase secrets set `
  --project-ref zhppvfabbjffmjgsiaza `
  "STORE_ORIGIN=https://<STORE-DOMAIN>" `
  "N8N_WEBHOOK_URL=https://<HUGGINGFACE-SPACE>.hf.space/webhook/bakhoor-order" `
  "N8N_WEBHOOK_TOKEN=<SAME-TOKEN-AS-N8N-HEADER-AUTH>"
```

`STORE_ORIGIN` هو أصل الموقع المنشور فقط، بلا مسار أو query. يجب أن يطابق قيمة `Origin` التي يرسلها المتصفح؛ لا تستخدم عنواناً افتراضياً. قيمة `N8N_WEBHOOK_URL` هي Production URL المنسوخ من n8n، وقيمة التوكن تطابق اعتماد Header Auth حرفياً. لا تعِد ضبط التوكن إن لم تكن تملك القيمة نفسها في اعتماد n8n.

بعدها اختبر من المتجر بطلب حقيقي منخفض المخاطر ورقم هاتف تجريبي مصرح به. راجع رقم الطلب في `orders`، وانخفاض المخزون، وسجل `sent` في `whatsapp_notification_dispatches`، ثم تحقق من وصول الرسالة.

## 9. Checklist للتحقق النهائي

- [ ] Space على Hugging Face يعمل ويعرض واجهة n8n عبر HTTPS.
- [ ] Instance `195765` ظاهر في UltraMsg بحالة `connected`.
- [ ] اعتمادات n8n تحفظ توكن n8n وتوكن UltraMsg في أماكنها السرية فقط.
- [ ] Workflow منشور وظهر بحالة `Active`.
- [ ] Edge Function `notify-order` منشورة بالإصدار الجديد وحالتها `ACTIVE`.
- [ ] أسرار `STORE_ORIGIN` و`N8N_WEBHOOK_URL` و`N8N_WEBHOOK_TOKEN` موجودة.
- [ ] إرسال طلب تجريبي من المتجر يتم بنجاح واختياري بمخزون معلوم.
- [ ] رقم الطلب يظهر في جدول `orders` وعناصره وصافي الإجمالي صحيحة.
- [ ] المخزون الكلي للمنتج انخفض بالكمية المطلوبة.
- [ ] توجد حالة إرسال في `whatsapp_notification_dispatches` ولا تبقى علامة `pending`.
- [ ] تصل رسالة واتساب واحدة إلى العميل من UltraMsg دون تكرار.
- [ ] أغلق اللابتوب وافتحه لاحقاً؛ اختباراً ثانياً يجب أن تصل الإشعارات دون تشغيل اللابتوب أو n8n المحلي.
