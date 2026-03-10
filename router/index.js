'use strict';

const express = require('express');
const crypto = require('crypto');
const { SecretManagerServiceClient } = require('@google-cloud/secret-manager');
const { GoogleAuth } = require('google-auth-library');

const app = express();
const secretClient = new SecretManagerServiceClient();
const auth = new GoogleAuth();

const PORT = process.env.PORT || 8080;
const TENANTS = JSON.parse(process.env.TENANTS_JSON || '{}');

// -------------------------------------------------------------------------
// Secret cache (in-memory, TTL 5 min)
// -------------------------------------------------------------------------
const secretCache = new Map();
const SECRET_TTL_MS = 5 * 60 * 1000;

async function getSecret(resourceName) {
  const cached = secretCache.get(resourceName);
  if (cached && Date.now() - cached.ts < SECRET_TTL_MS) return cached.value;

  const [version] = await secretClient.accessSecretVersion({ name: resourceName });
  const value = version.payload.data.toString('utf8');
  secretCache.set(resourceName, { value, ts: Date.now() });
  return value;
}

// -------------------------------------------------------------------------
// ID token cache for Cloud Run service-to-service auth
// -------------------------------------------------------------------------
const tokenCache = new Map();
const TOKEN_TTL_MS = 50 * 60 * 1000; // refresh 10 min before 1h expiry

async function getAuthHeader(targetUrl) {
  const cached = tokenCache.get(targetUrl);
  if (cached && Date.now() - cached.ts < TOKEN_TTL_MS) return cached.header;

  const client = await auth.getIdTokenClient(targetUrl);
  const headers = await client.getRequestHeaders();
  const header = headers.Authorization;
  tokenCache.set(targetUrl, { header, ts: Date.now() });
  return header;
}

// -------------------------------------------------------------------------
// Webhook validation
// -------------------------------------------------------------------------
function validateTelegram(req, webhookSecret) {
  const token = req.headers['x-telegram-bot-api-secret-token'];
  if (!token || !webhookSecret) return false;
  return crypto.timingSafeEqual(
    Buffer.from(token),
    Buffer.from(webhookSecret)
  );
}

function validateSlack(rawBody, headers, signingSecret) {
  const timestamp = headers['x-slack-request-timestamp'];
  const signature = headers['x-slack-signature'];
  if (!timestamp || !signature) return false;

  if (Math.abs(Math.floor(Date.now() / 1000) - parseInt(timestamp, 10)) > 300) {
    return false;
  }

  const expected =
    'v0=' +
    crypto.createHmac('sha256', signingSecret).update(`v0:${timestamp}:${rawBody}`).digest('hex');

  return crypto.timingSafeEqual(Buffer.from(expected), Buffer.from(signature));
}

// -------------------------------------------------------------------------
// Tenant lookup
// -------------------------------------------------------------------------
function findTenantByTelegramUid(uid) {
  for (const [id, t] of Object.entries(TENANTS)) {
    if (t.telegram_enabled && String(t.telegram_user_id) === String(uid)) {
      return { id, ...t };
    }
  }
  return null;
}

function findTenantBySlackChannel(channelId) {
  for (const [id, t] of Object.entries(TENANTS)) {
    if (t.slack_enabled && t.slack_channel_id === channelId) {
      return { id, ...t };
    }
  }
  return null;
}

// -------------------------------------------------------------------------
// Middleware — capture raw body for Slack HMAC
// -------------------------------------------------------------------------
app.use(
  express.json({
    limit: '1mb',
    verify: (req, _res, buf) => {
      req.rawBody = buf.toString();
    },
  })
);

// -------------------------------------------------------------------------
// Health check
// -------------------------------------------------------------------------
app.get('/health', (_req, res) => res.json({ status: 'ok' }));

// -------------------------------------------------------------------------
// Telegram webhook
// -------------------------------------------------------------------------
app.post('/webhook/telegram', async (req, res) => {
  try {
    const update = req.body;
    const uid =
      update?.message?.from?.id ??
      update?.callback_query?.from?.id ??
      update?.edited_message?.from?.id;

    if (!uid) return res.status(400).json({ error: 'no user id in update' });

    const tenant = findTenantByTelegramUid(uid);
    if (!tenant) return res.status(403).json({ error: 'unknown user' });

    // Validate webhook secret
    const webhookSecret = await getSecret(tenant.telegram_webhook_secret_name);
    if (!validateTelegram(req, webhookSecret)) {
      return res.status(401).json({ error: 'invalid telegram signature' });
    }

    // Forward to tenant Cloud Run
    const authHeader = await getAuthHeader(tenant.cloud_run_url);
    const upstream = await fetch(`${tenant.cloud_run_url}/webhook/telegram`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: authHeader,
        'X-Telegram-Bot-Api-Secret-Token': webhookSecret,
      },
      body: JSON.stringify(update),
    });

    res.status(upstream.status).send(await upstream.text());
  } catch (err) {
    console.error('telegram webhook error:', err.message);
    res.status(500).json({ error: 'internal error' });
  }
});

// -------------------------------------------------------------------------
// Slack webhook
// -------------------------------------------------------------------------
app.post('/webhook/slack', async (req, res) => {
  try {
    // Slack URL verification challenge
    if (req.body.type === 'url_verification') {
      return res.json({ challenge: req.body.challenge });
    }

    const channelId = req.body?.event?.channel;
    if (!channelId) return res.status(400).json({ error: 'no channel in event' });

    const tenant = findTenantBySlackChannel(channelId);
    if (!tenant) return res.status(403).json({ error: 'unknown channel' });

    // Validate Slack signature
    const signingSecret = await getSecret(tenant.slack_signing_secret_name);
    if (!validateSlack(req.rawBody, req.headers, signingSecret)) {
      return res.status(401).json({ error: 'invalid slack signature' });
    }

    // Forward to tenant Cloud Run
    const authHeader = await getAuthHeader(tenant.cloud_run_url);
    const upstream = await fetch(`${tenant.cloud_run_url}/webhook/slack`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: authHeader,
      },
      body: req.rawBody,
    });

    res.status(upstream.status).send(await upstream.text());
  } catch (err) {
    console.error('slack webhook error:', err.message);
    res.status(500).json({ error: 'internal error' });
  }
});

// -------------------------------------------------------------------------
// Start
// -------------------------------------------------------------------------
app.listen(PORT, () => {
  console.log(`router listening on :${PORT} — ${Object.keys(TENANTS).length} tenant(s)`);
});
