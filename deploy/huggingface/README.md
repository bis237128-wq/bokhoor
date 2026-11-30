---
title: n8n on Hugging Face Spaces
emoji: 🐳
colorFrom: yellow
colorTo: red
sdk: docker
app_port: 7860
pinned: false
---

# n8n with Supabase PostgreSQL

Create a Docker Space. The Space repository must have `Dockerfile` and this README with its YAML metadata at the repository root. Copy the files from this directory to that root when using a separate Space repository; this monorepo's Dockerfile is nested and is not discovered automatically. Then add the settings from `huggingface.env.example` under **Settings > Variables and secrets**. Replace every example value with the values from your Space and Supabase project; never commit real credentials or keys.

Add database connection details and public URL settings as **Variables**. Add `DB_POSTGRESDB_PASSWORD` and a newly generated, strong `N8N_ENCRYPTION_KEY` as **Secrets**. Keep the encryption key unchanged and backed up: n8n needs it to decrypt saved credentials after a restart.

Use a Supabase PostgreSQL connection endpoint reachable from the Space, database, user, and port shown in your project's connection details. SSL is enabled in the example. If the direct database host is not reachable, use the Supabase session pooler connection details (not transaction pooling for n8n). Workflows and credentials are stored in PostgreSQL, not the Space's temporary filesystem.

Set `N8N_HOST` to the Hugging Face hostname without `https://`, and set `WEBHOOK_URL` and `N8N_EDITOR_BASE_URL` to `https://` plus that exact hostname and a trailing `/`. The production webhook URL is `https://<space-host>/webhook/bakhoor-order`.

Keep database passwords and `N8N_ENCRYPTION_KEY` in Hugging Face Secrets. Public URLs and non-secret service values may be Variables. Back up the encryption key and never change it while credentials are stored.

Hugging Face free hardware may pause or sleep when idle and is not an always-on SLA. For dependable 24/7 notification delivery, select hardware/tier that does not sleep, monitor Space health, and test delivery while the store laptop is off.
