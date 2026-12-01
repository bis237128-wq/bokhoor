import "dotenv/config";
import { createCipheriv, createDecipheriv, randomBytes, timingSafeEqual } from "node:crypto";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import express from "express";
import makeWASocket, {
  BufferJSON,
  DisconnectReason,
  initAuthCreds,
  proto,
} from "@whiskeysockets/baileys";
import { createClient } from "@supabase/supabase-js";
import pino from "pino";
import qrcode from "qrcode-terminal";

const welcomeDelayMs = 2_000;
const authSessionId = "primary";

export function normalizePhone(value) {
  if (typeof value !== "string" && typeof value !== "number") return null;

  const digits = String(value)
    .replace(/[٠-٩]/g, (digit) => String("٠١٢٣٤٥٦٧٨٩".indexOf(digit)))
    .replace(/[۰-۹]/g, (digit) => String("۰۱۲۳۴۵۶۷۸۹".indexOf(digit)))
    .replace(/\D/g, "");
  let normalized = digits.startsWith("00") ? digits.slice(2) : digits;

  if (/^01[0125]\d{8}$/.test(normalized)) {
    normalized = `20${normalized.slice(1)}`;
  } else if (/^1[0125]\d{8}$/.test(normalized)) {
    normalized = `20${normalized}`;
  }

  return /^[1-9]\d{7,14}$/.test(normalized) ? normalized : null;
}

export function shouldDisplayQr(value = process.env.SHOW_WHATSAPP_QR) {
  return String(value ?? "true").toLowerCase() !== "false";
}

function getEncryptionKey(value) {
  if (!/^[\da-f]{64}$/i.test(value ?? "")) {
    throw new Error("SESSION_ENCRYPTION_KEY must be exactly 64 hexadecimal characters");
  }
  return Buffer.from(value, "hex");
}

export function encryptAuthState(state, key) {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key, iv);
  const plaintext = Buffer.from(JSON.stringify(state, BufferJSON.replacer), "utf8");
  const encrypted = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  return [
    iv.toString("base64"),
    cipher.getAuthTag().toString("base64"),
    encrypted.toString("base64"),
  ].join(".");
}

export function decryptAuthState(value, key) {
  const parts = String(value).split(".");
  if (parts.length !== 3) throw new Error("Encrypted WhatsApp session has an invalid format");

  const [iv, authTag, encrypted] = parts.map((part) => Buffer.from(part, "base64"));
  if (iv.length !== 12 || authTag.length !== 16 || encrypted.length === 0) {
    throw new Error("Encrypted WhatsApp session is incomplete");
  }

  const decipher = createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(authTag);
  const plaintext = Buffer.concat([decipher.update(encrypted), decipher.final()]);
  return JSON.parse(plaintext.toString("utf8"), BufferJSON.reviver);
}

function cleanText(value, maxLength) {
  return String(value ?? "").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, maxLength);
}

export function formatWelcomeMessage(payload) {
  const name = cleanText(payload?.name, 100);
  const orderId = cleanText(payload?.order_id, 100);
  const total = Number(payload?.total);
  const items = payload?.items;

  if (!name || !orderId || !Number.isFinite(total) || total <= 0) {
    throw new TypeError("name, order_id, and a positive total are required");
  }
  if (!Array.isArray(items) || items.length === 0 || items.length > 50) {
    throw new TypeError("items must contain between 1 and 50 products");
  }

  const itemLines = items.map((item) => {
    const itemName = cleanText(item?.name, 150);
    const variant = cleanText(item?.variant, 100);
    const quantity = Number(item?.quantity);
    const subtotal = Number(item?.subtotal);
    if (!itemName || !Number.isInteger(quantity) || quantity <= 0 ||
      !Number.isFinite(subtotal) || subtotal <= 0) {
      throw new TypeError("An order item is invalid");
    }

    const variantText = variant ? ` (${variant})` : "";
    return `• ${itemName}${variantText} × ${quantity} — ${subtotal} ج.م`;
  });
  const itemTotal = items.reduce((sum, item) => sum + Number(item.subtotal), 0);
  if (Math.abs(itemTotal - total) > 0.01) {
    throw new TypeError("The order total does not match the item details");
  }

  const message = [
    "🌿 *متجر بخور الشيخ*",
    `مرحبًا يا ${name}، تم استلام طلبك بنجاح.`,
    `🔖 رقم الطلب: ${orderId}`,
    "📦 ملخص المنتجات:",
    ...itemLines,
    `💰 الإجمالي: ${total} ج.م`,
    "سنتواصل معك قريبًا لتأكيد التفاصيل.",
  ].join("\n");

  if (message.length > 4096) throw new TypeError("The welcome message is too long");
  return message;
}

function constantTimeEqual(candidate, expected) {
  const candidateBuffer = Buffer.from(String(candidate ?? ""));
  const expectedBuffer = Buffer.from(expected);
  return candidateBuffer.length === expectedBuffer.length &&
    timingSafeEqual(candidateBuffer, expectedBuffer);
}

function validateAuthState(value) {
  if (!value || typeof value !== "object" ||
    !value.creds || typeof value.creds !== "object" ||
    !value.keys || typeof value.keys !== "object" || Array.isArray(value.keys)) {
    throw new Error("Stored WhatsApp session is invalid");
  }
  return value;
}

async function createAuthStorage(supabase, encryptionKey) {
  const localAuthFile = resolve(process.cwd(), "auth_info_baileys", "auth_state.json");
  const { data: storedRow, error: readError } = await supabase
    .from("whatsapp_sessions")
    .select("encrypted_state")
    .eq("session_id", authSessionId)
    .maybeSingle();

  if (readError) throw new Error(`Unable to load WhatsApp session from Supabase: ${readError.message}`);

  let storedState;
  if (storedRow?.encrypted_state) {
    storedState = validateAuthState(decryptAuthState(storedRow.encrypted_state, encryptionKey));
  } else {
    let localCiphertext = null;
    try {
      localCiphertext = await readFile(localAuthFile, "utf8");
    } catch (error) {
      if (error?.code !== "ENOENT") throw error;
    }

    storedState = localCiphertext
      ? validateAuthState(decryptAuthState(localCiphertext, encryptionKey))
      : { creds: initAuthCreds(), keys: {} };
  }

  const state = { creds: storedState.creds };
  let keyData = storedState.keys;
  let saveQueue = Promise.resolve();

  const save = () => {
    const ciphertext = encryptAuthState({ creds: state.creds, keys: keyData }, encryptionKey);
    const operation = saveQueue.then(async () => {
      await mkdir(dirname(localAuthFile), { recursive: true, mode: 0o700 });
      const temporaryPath = `${localAuthFile}.${process.pid}.tmp`;
      await writeFile(temporaryPath, ciphertext, { encoding: "utf8", mode: 0o600 });
      await rename(temporaryPath, localAuthFile);

      const { error } = await supabase.from("whatsapp_sessions").upsert({
        session_id: authSessionId,
        encrypted_state: ciphertext,
        updated_at: new Date().toISOString(),
      }, { onConflict: "session_id" });
      if (error) throw new Error(`Unable to persist WhatsApp session to Supabase: ${error.message}`);
    });
    saveQueue = operation.catch(() => {});
    return operation;
  };

  const authState = {
    creds: state.creds,
    keys: {
      get: async (type, ids) => {
        const values = {};
        for (const id of ids) {
          let value = keyData[type]?.[id] ?? null;
          if (type === "app-state-sync-key" && value) {
            value = proto.Message.AppStateSyncKeyData.fromObject(value);
          }
          values[id] = value;
        }
        return values;
      },
      set: async (data) => {
        for (const [type, entries] of Object.entries(data)) {
          keyData[type] ??= {};
          for (const [id, value] of Object.entries(entries)) {
            if (value == null) delete keyData[type][id];
            else keyData[type][id] = value;
          }
          if (Object.keys(keyData[type]).length === 0) delete keyData[type];
        }
        await save();
      },
    },
  };

  await save();
  return {
    state: authState,
    save,
    reset: async () => {
      state.creds = initAuthCreds();
      authState.creds = state.creds;
      keyData = {};
      await save();
    },
  };
}

function getConfig() {
  const port = Number(process.env.PORT ?? 3000);
  const apiKey = process.env.BOT_API_KEY ?? "";
  const supabaseUrl = process.env.SUPABASE_URL ?? "";
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY ?? "";
  const encryptionKey = getEncryptionKey(process.env.SESSION_ENCRYPTION_KEY ?? "");

  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("PORT is invalid");
  if (apiKey.length < 32) throw new Error("BOT_API_KEY must contain at least 32 characters");
  if (!supabaseUrl || !serviceRoleKey) {
    throw new Error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required");
  }

  return { port, apiKey, supabaseUrl, serviceRoleKey, encryptionKey };
}

let connectionStatus = "connecting";
let activeSocket = null;
let authStorage = null;
let reconnectTimer = null;
let isStartingSocket = false;
let isShuttingDown = false;
let httpServer = null;

const logger = pino({ level: process.env.LOG_LEVEL ?? "info" });

function scheduleReconnect(delayMs = 5_000) {
  if (isShuttingDown || reconnectTimer) return;
  connectionStatus = "connecting";
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    void connectWhatsApp();
  }, delayMs);
  reconnectTimer.unref();
}

async function connectWhatsApp() {
  if (isStartingSocket || isShuttingDown) return;
  isStartingSocket = true;
  connectionStatus = "connecting";

  try {
    const socket = makeWASocket({
      auth: authStorage.state,
      logger: logger.child({ component: "baileys" }),
      printQRInTerminal: false,
      markOnlineOnConnect: false,
      syncFullHistory: false,
    });
    activeSocket = socket;

    socket.ev.on("creds.update", (update) => {
      Object.assign(authStorage.state.creds, update);
      void authStorage.save().catch((error) => {
        logger.error({ err: error }, "Failed to persist WhatsApp credentials");
      });
    });

    socket.ev.on("connection.update", (update) => {
      if (update.connection === "open") {
        connectionStatus = "connected";
        logger.info("WhatsApp connection is ready");
      } else if (update.qr) {
        connectionStatus = "qr_ready";
        if (shouldDisplayQr()) {
          logger.info("Scan the WhatsApp QR code shown below");
          qrcode.generate(update.qr, { small: true });
        } else {
          logger.info("WhatsApp QR output is disabled");
        }
      } else if (update.connection === "connecting") {
        connectionStatus = "connecting";
      } else if (update.connection === "close") {
        activeSocket = null;
        connectionStatus = "connecting";
        const statusCode = update.lastDisconnect?.error?.output?.statusCode;
        if (statusCode === DisconnectReason.loggedOut) {
          logger.warn("WhatsApp session logged out; a new QR code will be required");
          void authStorage.reset()
            .then(() => scheduleReconnect(1_000))
            .catch((error) => logger.error({ err: error }, "Failed to reset logged-out WhatsApp session"));
        } else {
          logger.warn({ statusCode }, "WhatsApp disconnected; reconnecting");
          scheduleReconnect();
        }
      }
    });
  } catch (error) {
    activeSocket = null;
    connectionStatus = "connecting";
    logger.error({ err: error }, "Unable to initialize WhatsApp connection");
    scheduleReconnect();
  } finally {
    isStartingSocket = false;
  }
}

function createApp(apiKey) {
  const app = express();
  app.disable("x-powered-by");
  app.use(express.json({ limit: "32kb", strict: true }));

  const healthResponse = (_request, response) => {
    response.json({ ok: true, service: "bakhoor-whatsapp-bot", whatsapp: connectionStatus });
  };
  app.get("/", healthResponse);
  app.get("/health", healthResponse);

  app.post("/send-welcome", async (request, response) => {
    if (!constantTimeEqual(request.get("x-api-key"), apiKey)) {
      return response.status(401).json({ ok: false, error: "Unauthorized" });
    }
    if (connectionStatus !== "connected" || !activeSocket?.user) {
      return response.status(503).json({ ok: false, error: "WhatsApp is not connected" });
    }

    const payload = request.body;
    const recipient = normalizePhone(payload?.phone);
    if (!recipient) {
      return response.status(400).json({ ok: false, error: "A valid phone number is required" });
    }

    const botNumber = String(activeSocket.user.id ?? "").split("@")[0].split(":")[0].replace(/\D/g, "");
    if (botNumber && recipient === botNumber) {
      return response.status(400).json({ ok: false, error: "Recipient cannot be the connected WhatsApp number" });
    }

    let message;
    try {
      message = formatWelcomeMessage(payload);
    } catch (error) {
      return response.status(400).json({
        ok: false,
        error: error instanceof Error ? error.message : "Invalid order details",
      });
    }

    await new Promise((resolvePromise) => setTimeout(resolvePromise, welcomeDelayMs));
    if (connectionStatus !== "connected" || !activeSocket) {
      return response.status(503).json({ ok: false, error: "WhatsApp disconnected before sending" });
    }

    try {
      const sent = await activeSocket.sendMessage(`${recipient}@s.whatsapp.net`, { text: message });
      const messageId = sent?.key?.id;
      if (!messageId) {
        return response.status(502).json({ ok: false, error: "WhatsApp did not return a message ID" });
      }
      return response.status(202).json({ ok: true, accepted: true, messageId });
    } catch (error) {
      logger.error({ err: error }, "WhatsApp welcome message send failed");
      return response.status(502).json({ ok: false, error: "WhatsApp message could not be sent" });
    }
  });

  app.use((error, _request, response, _next) => {
    if (error instanceof SyntaxError || error?.type === "entity.too.large") {
      return response.status(error?.type === "entity.too.large" ? 413 : 400)
        .json({ ok: false, error: "Invalid or oversized JSON request" });
    }
    logger.error({ err: error }, "Unhandled HTTP request error");
    return response.status(500).json({ ok: false, error: "Internal server error" });
  });

  return app;
}

async function start() {
  const config = getConfig();
  const supabase = createClient(config.supabaseUrl, config.serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  authStorage = await createAuthStorage(supabase, config.encryptionKey);

  httpServer = createApp(config.apiKey).listen(config.port, "0.0.0.0", () => {
    logger.info({ port: config.port }, "WhatsApp bot HTTP server is listening");
  });
  void connectWhatsApp();
}

function shutdown() {
  if (isShuttingDown) return;
  isShuttingDown = true;
  if (reconnectTimer) clearTimeout(reconnectTimer);
  activeSocket?.end(new Error("Server is shutting down"));
  void authStorage?.save().catch((error) => {
    logger.error({ err: error }, "Failed to save WhatsApp session during shutdown");
  });
  httpServer?.close();
}

process.once("SIGINT", shutdown);
process.once("SIGTERM", shutdown);

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  void start().catch((error) => {
    logger.fatal({ err: error }, "WhatsApp bot startup failed");
    process.exitCode = 1;
  });
}
