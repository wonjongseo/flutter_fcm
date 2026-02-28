import express from "express";
import cors from "cors";
import admin from "firebase-admin";
import fs from "fs";
import jwt from "jsonwebtoken";
import http2 from "http2";

const app = express();
app.use(cors());
app.use(express.json());

// ===============================
// Firebase Admin (FCM)
// ===============================
const serviceAccount = JSON.parse(fs.readFileSync("./serviceAccountKey.json", "utf8"));
admin.initializeApp({ credential: admin.credential.cert(serviceAccount) });

// ===============================
// In-memory stores (테스트용)
// ===============================
const fcmByDeviceId = new Map(); // deviceId -> fcmToken
const voipByDeviceId = new Map(); // deviceId -> voipToken

// ===============================
// 0) Health check
// ===============================
app.get("/", (req, res) => res.send("OK"));

// ===============================
// 1) FCM 토큰 등록 (기존)
// ===============================
app.post("/register", (req, res) => {
  const { token, platform, deviceId } = req.body ?? {};
  if (!token) return res.status(400).json({ ok: false, error: "token is required" });
  if (!deviceId) return res.status(400).json({ ok: false, error: "deviceId is required" });

  fcmByDeviceId.set(String(deviceId), String(token));

  return res.json({
    ok: true,
    count: fcmByDeviceId.size,
    stored: Array.from(fcmByDeviceId.entries()).slice(-10),
    meta: { platform, deviceId },
  });
});

// ===============================
// 1-2) iOS VoIP 토큰 등록 (추가)
//  - iOS 앱에서 PushKit으로 받은 voipToken을 여기로 보내서 저장
// ===============================
app.post("/register-voip", (req, res) => {
  const { token, platform, deviceId } = req.body ?? {};
  if (!token) return res.status(400).json({ ok: false, error: "token is required" });
  if (!deviceId) return res.status(400).json({ ok: false, error: "deviceId is required" });

  voipByDeviceId.set(String(deviceId), String(token));

  return res.json({
    ok: true,
    count: voipByDeviceId.size,
    stored: Array.from(voipByDeviceId.entries()).slice(-10),
    meta: { platform, deviceId },
  });
});

// ===============================
// 2) 토큰 목록 확인 (기존 + VoIP 추가)
// ===============================
app.get("/tokens", (req, res) => {
  res.json({
    ok: true,
    fcmCount: fcmByDeviceId.size,
    voipCount: voipByDeviceId.size,
    fcmByDeviceId: Object.fromEntries(fcmByDeviceId),
    voipByDeviceId: Object.fromEntries(voipByDeviceId),
  });
});

// ===============================
// 3) FCM 알림 발송 (기존)
// ===============================
app.post("/send", async (req, res) => {
  try {
    const { title, body, data } = req.body ?? {};
    const targetTokens = Array.from(fcmByDeviceId.values());
    if (targetTokens.length === 0) {
      return res.status(400).json({ ok: false, error: "no fcm tokens registered" });
    }

    const safeData = {};
    if (data && typeof data === "object") {
      for (const [k, v] of Object.entries(data)) safeData[k] = String(v);
    }

    const message = {
      tokens: targetTokens,
      notification: {
        title: title ?? "Test Push",
        body: body ?? "Hello from Express",
      },
      data: safeData,
      apns: {
        headers: {
          "apns-priority": "10",
          "apns-push-type": "alert",
        },
        payload: {
          aps: {
            alert: {
              title: title ?? "Test Push",
              body: body ?? "Hello from Express",
            },
            sound: "default",
          },
        },
      },
      android: {
        priority: "high",
        notification: {
          channelId: "high_importance_channel",
          visibility: "public",
          priority: "max",
        },
      },
    };

    const result = await admin.messaging().sendEachForMulticast(message);

    const failed = [];
    result.responses.forEach((r, idx) => {
      if (!r.success) failed.push({ token: message.tokens[idx], error: r.error?.message });
    });

    for (const [deviceId, token] of fcmByDeviceId.entries()) {
      const hasUnregistered = failed.some(
        (f) => f.token === token && f.error?.includes("registration-token-not-registered"),
      );
      if (hasUnregistered) fcmByDeviceId.delete(deviceId);
    }

    return res.json({
      ok: true,
      successCount: result.successCount,
      failureCount: result.failureCount,
      failed,
      remainingTokenCount: fcmByDeviceId.size,
    });
  } catch (e) {
    return res.status(500).json({ ok: false, error: String(e) });
  }
});

// ======================================================
// 4) APNs VoIP Push 발송 (추가)
//  - iOS 수신 전화 "깨우기" 목적
//  - payload에 callId, callerName 넣어서 iOS PushKit이 받게 함
// ======================================================

// ---- 설정값(너가 채워야 함) ----
// Apple Developer Team ID
const APNS_TEAM_ID = process.env.APNS_TEAM_ID ?? "6B7JBM5DS9";
// APNs Auth Key의 Key ID
const APNS_KEY_ID = process.env.APNS_KEY_ID ?? "355G43YC2C";
// p8 파일 경로
const APNS_P8_PATH = process.env.APNS_P8_PATH ?? "./fcmTest_AuthKey_355G43YC2C.p8";

// (중요) VoIP push는 일반 번들ID가 아니라
// "VoIP용 토픽"을 써야 함: 보통  <bundleId>.voip
// 예: com.wonjongseo.testAPNs.voip
const APNS_VOIP_TOPIC = process.env.APNS_VOIP_TOPIC ?? "com.wonjongseo.testAPNs.voip";

// 샌드박스/프로덕션
// - 디버그 빌드(iOS Development)로 테스트면 보통 sandbox
// - TestFlight/AppStore는 production
const APNS_USE_SANDBOX = (process.env.APNS_USE_SANDBOX ?? "true") === "true";

// ------------------------------------------------------

// APNs용 JWT 만들기 (p8로 서명)
function makeApnsJwt() {
  const privateKey = fs.readFileSync(APNS_P8_PATH, "utf8");

  return jwt.sign({ iss: APNS_TEAM_ID, iat: Math.floor(Date.now() / 1000) }, privateKey, {
    algorithm: "ES256",
    header: { alg: "ES256", kid: APNS_KEY_ID },
  });
}

// HTTP/2로 APNs VoIP Push 보내기
function sendVoipPushToApns({ deviceToken, payload }) {
  return new Promise((resolve, reject) => {
    const jwtToken = makeApnsJwt();

    const host = APNS_USE_SANDBOX ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const client = http2.connect(`https://${host}`, {
      // APNs는 TLS 위 HTTP/2
      // Node가 ALPN으로 h2 협상하도록 둠
    });

    client.on("error", (err) => {
      reject(err);
    });

    // HTTP/2 헤더는 ":method", ":path" 같은 pseudo-header를 사용
    const reqHeaders = {
      ":method": "POST",
      ":path": `/3/device/${deviceToken}`,

      authorization: `bearer ${jwtToken}`,
      "apns-push-type": "voip",
      "apns-topic": APNS_VOIP_TOPIC, // 예: com.wonjongseo.testAPNs.voip
      "apns-priority": "10",
      "content-type": "application/json",
    };

    const req = client.request(reqHeaders);

    let respData = "";
    let respHeaders = null;

    req.setEncoding("utf8");

    // 응답 헤더 수신
    req.on("response", (headers) => {
      respHeaders = headers;
    });

    // 응답 바디 수신
    req.on("data", (chunk) => {
      respData += chunk;
    });

    req.on("end", () => {
      // HTTP/2 status는 ":status"로 옴
      const status = respHeaders?.[":status"];

      client.close();

      if (status === 200) {
        resolve({ ok: true, status, body: respData || "" });
      } else {
        resolve({ ok: false, status, body: respData || "" });
      }
    });

    req.on("error", (err) => {
      client.close();
      reject(err);
    });

    // payload 전송
    req.write(JSON.stringify(payload));
    req.end();
  });
}
// 4-1) 저장된 VoIP 토큰들에 “전화 인입” 보내기
app.post("/voip/invite", async (req, res) => {
  try {
    const { callId, callerName } = req.body ?? {};
    const targetTokens = Array.from(voipByDeviceId.values());

    if (targetTokens.length === 0) {
      return res.status(400).json({ ok: false, error: "no voip tokens registered" });
    }

    // iOS AppDelegate에서 payload.dictionaryPayload["callId"], ["callerName"]로 읽을 거라
    // payload 최상위에 callId/callerName 넣어줌.
    // (APNs의 aps는 필수는 아니지만, 일부 환경에서 안정성을 위해 포함하는 경우가 있음)
    const apnsPayload = {
      aps: {
        // VoIP push는 alert가 목적이 아니라 "깨우기/콜킷" 목적이라
        // 일반 알림처럼 alert를 꼭 넣을 필요는 없음.
        // content-available은 일반 remote-notification에서 흔하지만,
        // VoIP push에서는 push-type=voip가 핵심.
      },
      callId: String(callId ?? ""),
      callerName: String(callerName ?? "Unknown"),
    };

    const results = [];
    for (const token of targetTokens) {
      const r = await sendVoipPushToApns({
        deviceToken: token,
        payload: apnsPayload,
      });
      results.push({ token, ...r });
    }

    // 불량 VoIP 토큰 정리
    for (const [deviceId, token] of voipByDeviceId.entries()) {
      const hasUnregistered = results.some(
        (r) => r.token === token && !r.ok && (r.status === 410 || (r.body && r.body.includes("Unregistered"))),
      );
      if (hasUnregistered) voipByDeviceId.delete(deviceId);
    }

    const okCount = results.filter((r) => r.ok).length;
    const failCount = results.length - okCount;

    return res.json({
      ok: true,
      sandbox: APNS_USE_SANDBOX,
      topic: APNS_VOIP_TOPIC,
      okCount,
      failCount,
      results,
      remainingVoipTokenCount: voipByDeviceId.size,
    });
  } catch (e) {
    return res.status(500).json({ ok: false, error: String(e) });
  }
});

/**
 * 발신 시작:
 * 1) calls/{callId} 문서 생성
 * 2) iOS VoIP push 전송(CallKit 울리기)
 */
app.post("/call/start", async (req, res) => {
  try {
    const { callId, callerName, calleeDeviceId } = req.body ?? {};
    const id = String(callId ?? `call_${Date.now()}`);
    const name = String(callerName ?? "Unknown");

    if (!calleeDeviceId) {
      return res.status(400).json({ ok: false, error: "calleeDeviceId is required" });
    }

    const targetVoipToken = voipByDeviceId.get(String(calleeDeviceId));
    const targetFcmToken = fcmByDeviceId.get(String(calleeDeviceId));
    if (!targetVoipToken && !targetFcmToken) {
      return res.status(404).json({ ok: false, error: "callee token not found" });
    }

    // 1) Firestore call 문서 생성
    await admin
      .firestore()
      .collection("calls")
      .doc(id)
      .set(
        {
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          status: "ringing",
          callerName: name,
          calleeDeviceId: String(calleeDeviceId),
        },
        { merge: true },
      );

    // 2) 플랫폼별 착신 푸시
    // - iOS: PushKit VoIP push (백그라운드/잠금화면 깨우기)
    // - Android: FCM 고우선순위 call 데이터 푸시
    const shouldSendVoip = Boolean(targetVoipToken);
    const shouldSendFcm = Boolean(targetFcmToken) && !shouldSendVoip;

    let pushedVoip = null;
    if (shouldSendVoip) {
      const apnsPayload = { aps: {}, callId: id, callerName: name };
      pushedVoip = await sendVoipPushToApns({
        deviceToken: targetVoipToken,
        payload: apnsPayload,
      });
    }

    let pushedFcm = null;
    if (shouldSendFcm) {
      pushedFcm = await admin.messaging().send({
        token: targetFcmToken,
        data: {
          type: "incoming_call",
          route: "/call",
          callId: id,
          callerName: name,
        },
        android: {
          priority: "high",
          ttl: 60000,
        },
        apns: {
          headers: {
            "apns-push-type": "alert",
            "apns-priority": "10",
          },
          payload: {
            aps: {
              sound: "default",
            },
          },
        },
      });
    }

    return res.json({
      ok: true,
      callId: id,
      pushedVoip,
      pushedFcm,
      shouldSendVoip,
      shouldSendFcm,
    });
  } catch (e) {
    console.log(e);

    return res.status(500).json({ ok: false, error: String(e) });
  }
});
// ======================================================

app.listen(3000, "0.0.0.0", () => console.log("FCM test server listening on http://localhost:3000"));
