import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const allowedOrigin = Deno.env.get("STORE_ORIGIN") ?? "";
const ultraMsgEndpoint = "https://api.ultramsg.com/instance195765/messages/chat";
const customerWelcomeDelayMs = 15_000;
const corsHeaders = {
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Origin": allowedOrigin,
  "Vary": "Origin",
};

function jsonResponse(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function normalizeEgyptianMobile(value: unknown): string | null {
  let digits = String(value ?? "").replace(/\D/g, "");
  if (digits.startsWith("0020")) digits = digits.slice(2);
  if (digits.startsWith("0")) digits = `20${digits.slice(1)}`;
  if (digits.length === 10 && digits.startsWith("1")) digits = `20${digits}`;
  return /^201[0125]\d{8}$/.test(digits) ? digits : null;
}

type OrderItem = {
  product_id: number;
  name: string;
  variant: string;
  quantity: number;
  unit_price: number;
  subtotal: number;
};

function normalizeOrderItems(value: unknown): OrderItem[] | null {
  if (!Array.isArray(value) || value.length === 0 || value.length > 50) return null;

  const items: OrderItem[] = [];
  for (const rawItem of value) {
    if (!rawItem || typeof rawItem !== "object" || Array.isArray(rawItem)) return null;
    const item = rawItem as Record<string, unknown>;
    const productId = Number(item.product_id);
    const name = String(item.name ?? "").trim();
    const variant = String(item.variant ?? "").trim();
    const quantity = Number(item.quantity);
    const unitPrice = Number(item.unit_price);
    const subtotal = Number(item.subtotal);

    if (
      !Number.isSafeInteger(productId) || productId <= 0 ||
      !name || name.length > 150 ||
      !variant || variant.length > 100 ||
      !Number.isInteger(quantity) || quantity <= 0 || quantity > 999 ||
      !Number.isFinite(unitPrice) || unitPrice <= 0 ||
      !Number.isFinite(subtotal) || Math.abs(subtotal - unitPrice * quantity) > 0.01
    ) {
      return null;
    }

    items.push({ product_id: productId, name, variant, quantity, unit_price: unitPrice, subtotal });
  }

  return items;
}

function isUltraMsgAccepted(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const result = value as Record<string, unknown>;
  return result.sent === true || result.sent === "true" ||
    (typeof result.id === "string" && result.id.trim().length > 0);
}

function escapeHtml(value: string): string {
  const escapedCharacters: Record<string, string> = {
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  };
  return value.replace(/[&<>"']/g, (character) => escapedCharacters[character] ?? character);
}

function getUltraMsgFailureReason(
  response: Response,
  value: unknown,
  responseText: string,
): string | null {
  const result = value && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
  const nestedResult = result.result && typeof result.result === "object" &&
      !Array.isArray(result.result)
    ? result.result as Record<string, unknown>
    : {};
  const details = responseText.trim().slice(0, 4_000) || "Empty response";
  if (!response.ok) return `HTTP ${response.status}: ${details}`;

  const providerError = result.error ?? nestedResult.error;
  if (providerError) {
    const errorText = typeof providerError === "string"
      ? providerError
      : JSON.stringify(providerError);
    return `UltraMsg error: ${errorText || details}`;
  }

  const statuses = [result.status, result.instance_status, nestedResult.status, nestedResult.instance_status]
    .filter((status): status is string => typeof status === "string")
    .map((status) => status.trim().toLowerCase().replace(/[\s-]+/g, "_"));
  const isOffline = result.connected === false || result.online === false ||
    nestedResult.connected === false || nestedResult.online === false ||
    statuses.some((status) =>
      ["offline", "disconnected", "not_connected", "unconnected", "inactive"].includes(status)
    );
  if (isOffline) return `UltraMsg is not connected: ${details}`;
  if (!isUltraMsgAccepted(value)) return `UltraMsg did not confirm delivery: ${details}`;
  return null;
}

async function sendUltraMsgFailureAlert(
  order: { name: string; phone: string; orderNumber: string },
  errorText: string,
): Promise<void> {
  const apiKey = Deno.env.get("RESEND_API_KEY");
  if (!apiKey) {
    console.error("Resend alert failed: RESEND_API_KEY is not configured");
    return;
  }

  const html = `
    <h2>تعذر إرسال رسالة واتساب عبر UltraMsg</h2>
    <p><strong>الاسم:</strong> ${escapeHtml(order.name)}</p>
    <p><strong>الهاتف:</strong> ${escapeHtml(order.phone)}</p>
    <p><strong>رقم الطلب:</strong> ${escapeHtml(order.orderNumber || "غير متوفر")}</p>
    <p><strong>تفاصيل الخطأ:</strong></p>
    <pre>${escapeHtml(errorText)}</pre>
  `;

  try {
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: "onboarding@resend.dev",
        to: Deno.env.get("ADMIN_EMAIL") || "bis.237128@eia.edu.eg",
        subject: "⚠️ تنبيه: خلل في UltraMsg - متجر بخور الشيخ",
        html,
      }),
      signal: AbortSignal.timeout(15_000),
    });
    if (!response.ok) {
      const responseText = (await response.text()).slice(0, 1_000);
      console.error("Resend alert failed:", {
        status: response.status,
        response: responseText,
      });
    }
  } catch (error) {
    console.error("Resend alert request failed:", error instanceof Error ? error.message : "unknown error");
  }
}

function isWhatsAppBotAccepted(value: unknown): boolean {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const result = value as Record<string, unknown>;
  return result.ok === true && result.accepted === true &&
    typeof result.messageId === "string" && result.messageId.trim().length > 0;
}

function getWhatsAppBotEndpoint(value: string): string {
  const url = new URL(value);
  if (
    (url.protocol !== "https:" && url.hostname !== "localhost" && url.hostname !== "127.0.0.1") ||
    url.username ||
    url.password ||
    url.search ||
    url.hash
  ) {
    throw new Error("WHATSAPP_BOT_URL must be an HTTPS base URL without credentials or query parameters");
  }
  url.pathname = `${url.pathname.replace(/\/+$/, "")}/send-welcome`;
  return url.toString();
}

Deno.serve(async (request) => {
  const origin = request.headers.get("origin") ?? "";
  if (request.method === "OPTIONS") {
    return origin === allowedOrigin && allowedOrigin
      ? new Response("ok", { headers: corsHeaders })
      : new Response("forbidden", { status: 403 });
  }

  if (request.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed" });
  }

  if (!allowedOrigin || origin !== allowedOrigin) {
    return jsonResponse(403, { error: "Origin is not allowed" });
  }

  let body: { order_number?: unknown; notification_token?: unknown };
  try {
    body = await request.json();
  } catch {
    return jsonResponse(400, { error: "Invalid JSON" });
  }

  const orderNumber = String(body.order_number ?? "").trim();
  const notificationToken = String(body.notification_token ?? "").trim();
  if (!/^BKH-\d{10,}-(?:[A-Z0-9]{5}|[A-F0-9]{32})$/.test(orderNumber)) {
    return jsonResponse(400, { error: "Invalid order reference" });
  }
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(notificationToken)) {
    return jsonResponse(400, { error: "Invalid notification token" });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const whatsappBotUrl = Deno.env.get("WHATSAPP_BOT_URL")?.trim() ?? "";
  const whatsappBotApiKey = Deno.env.get("WHATSAPP_BOT_API_KEY")?.trim() ?? "";
  const ultraMsgToken = Deno.env.get("ULTRAMSG_TOKEN") ?? "";
  let whatsappBotEndpoint: string | null = null;
  if (whatsappBotUrl) {
    if (!whatsappBotApiKey) {
      return jsonResponse(503, { error: "WhatsApp bot authentication is not configured" });
    }
    try {
      whatsappBotEndpoint = getWhatsAppBotEndpoint(whatsappBotUrl);
    } catch {
      return jsonResponse(503, { error: "WhatsApp bot URL is invalid" });
    }
  }
  if (!supabaseUrl || !serviceRoleKey || (!whatsappBotEndpoint && !ultraMsgToken)) {
    return jsonResponse(503, { error: "Notification service is not configured" });
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: order, error: orderError } = await supabase
    .from("orders")
    .select("order_number, customer_name, customer_phone, customer_address, items, total_amount, created_at")
    .eq("order_number", orderNumber)
    .maybeSingle();

  if (orderError) {
    console.error("Order lookup failed:", orderError.message);
    return jsonResponse(503, { error: "Unable to verify the order" });
  }
  if (!order) {
    return jsonResponse(404, { error: "Order not found" });
  }

  const createdAt = Date.parse(order.created_at);
  if (!Number.isFinite(createdAt) || Date.now() - createdAt > 15 * 60 * 1000 || createdAt > Date.now() + 60_000) {
    return jsonResponse(403, { error: "Order is outside the notification window" });
  }

  const name = String(order.customer_name ?? "").trim();
  const phone = normalizeEgyptianMobile(order.customer_phone);
  const address = String(order.customer_address ?? "").trim();
  const total = Number(order.total_amount);
  const items = normalizeOrderItems(order.items);
  if (
    !name ||
    name.length > 100 ||
    !phone ||
    !address ||
    address.length > 500 ||
    !items ||
    !Number.isFinite(total) ||
    total <= 0 ||
    Math.abs(items.reduce((sum, item) => sum + item.subtotal, 0) - total) > 0.01
  ) {
    return jsonResponse(422, { error: "Order data is invalid" });
  }

  const message = `شكرًا يا ${name}، تم استلام طلبك من متجر بخور الشيخ وسيتم التواصل معك قريبًا.`;
  if (message.length > 4096) {
    return jsonResponse(422, { error: "Order message exceeds the WhatsApp message limit" });
  }
  const remainingWelcomeDelayMs = createdAt + customerWelcomeDelayMs - Date.now();
  if (remainingWelcomeDelayMs > 0) {
    await new Promise<void>((resolve) => setTimeout(resolve, remainingWelcomeDelayMs));
  }

  const { data: claimed, error: claimError } = await supabase.rpc(
    "claim_whatsapp_notification",
    { p_order_number: orderNumber, p_notification_token: notificationToken },
  );
  if (claimError) {
    console.error("Notification claim failed:", claimError.message);
    return jsonResponse(503, { error: "Unable to claim notification" });
  }
  if (claimed !== true) {
    return jsonResponse(409, { error: "Duplicate or rate-limited notification" });
  }

  let ultraMsgDeliveryAccepted = false;
  let ultraMsgFailureAlertSent = false;
  try {
    let response: Response;
    if (whatsappBotEndpoint) {
      response = await fetch(whatsappBotEndpoint, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-api-key": whatsappBotApiKey,
        },
        body: JSON.stringify({
          name,
          phone,
          order_id: order.order_number,
          total,
          items,
        }),
        signal: AbortSignal.timeout(30_000),
      });
    } else {
      const formData = new URLSearchParams({
        token: ultraMsgToken,
        to: phone,
        body: message,
      });
      response = await fetch(ultraMsgEndpoint, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: formData.toString(),
        signal: AbortSignal.timeout(30_000),
      });
    }

    const responseText = await response.text();
    let responseData: unknown = null;
    try {
      responseData = JSON.parse(responseText);
    } catch {
      responseData = null;
    }
    const ultraMsgFailureReason = whatsappBotEndpoint
      ? null
      : getUltraMsgFailureReason(response, responseData, responseText);
    const accepted = response.ok &&
      (whatsappBotEndpoint
        ? isWhatsAppBotAccepted(responseData)
        : ultraMsgFailureReason === null);
    ultraMsgDeliveryAccepted = accepted && !whatsappBotEndpoint;
    if (!accepted) {
      if (ultraMsgFailureReason) {
        await sendUltraMsgFailureAlert(
          { name, phone, orderNumber: String(order.order_number ?? "") },
          ultraMsgFailureReason,
        );
        ultraMsgFailureAlertSent = true;
      }
      const { error: updateError } = await supabase
        .from("whatsapp_notification_dispatches")
        .update({ status: "failed" })
        .eq("order_number", orderNumber);
      if (updateError) console.error("Failed to record notification failure:", updateError.message);
      console.error("WhatsApp provider rejected notification:", {
        provider: whatsappBotEndpoint ? "whatsapp-bot" : "ultramsg",
        status: response.status,
      });
      return jsonResponse(502, { error: "Notification delivery failed" });
    }

    const { error: updateError } = await supabase
      .from("whatsapp_notification_dispatches")
      .update({ status: "sent" })
      .eq("order_number", orderNumber);
    if (updateError) {
      console.error("Failed to record notification success:", updateError.message);
      return jsonResponse(503, { error: "Unable to record notification status" });
    }

    return jsonResponse(202, {
      accepted: true,
      provider: whatsappBotEndpoint ? "whatsapp-bot" : "ultramsg",
    });
  } catch (error) {
    if (!whatsappBotEndpoint && !ultraMsgDeliveryAccepted && !ultraMsgFailureAlertSent) {
      await sendUltraMsgFailureAlert(
        { name, phone, orderNumber: String(order.order_number ?? "") },
        error instanceof Error ? error.message : "Unknown UltraMsg request failure",
      );
      ultraMsgFailureAlertSent = true;
    }
    const { error: updateError } = await supabase
      .from("whatsapp_notification_dispatches")
      .update({ status: "failed" })
      .eq("order_number", orderNumber);
    if (updateError) console.error("Failed to record notification failure:", updateError.message);
    console.error("WhatsApp notification request failed:", error instanceof Error ? error.message : "unknown error");
    return jsonResponse(502, { error: "Notification delivery failed" });
  }
});
