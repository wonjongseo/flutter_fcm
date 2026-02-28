import express from "express";
import cors from "cors";
import admin from "firebase-admin";
import fs from "fs";

const app = express();
app.use(cors());
app.use(express.json());

// 서비스 계정 키 로드
const serviceAccount = JSON.parse(fs.readFileSync("./serviceAccountKey.json", "utf8"));
admin.initializeApp({ credential: admin.credential.cert(serviceAccount) });

// 메모리 저장소(테스트용)
const tokens = new Set(); // 중복 방지

// 1) 토큰 등록
app.post("/register", (req, res) => {
  const { token, platform, deviceId } = req.body ?? {};
  console.log(req.body);

  if (!token) return res.status(400).json({ ok: false, error: "token is required" });

  tokens.add(token);
  return res.json({
    ok: true,
    count: tokens.size,
    stored: Array.from(tokens).slice(-10), // 마지막 10개만 보여줌
    meta: { platform, deviceId },
  });
});

app.get("/", (req, res) => {
  res.send("OK");
});
// 2) 토큰 목록 확인(편의)
app.get("/tokens", (req, res) => {
  res.json({ ok: true, count: tokens.size, tokens: Array.from(tokens) });
});

// 3) 알림 발송 (저장된 모든 토큰에 발송)
app.post("/send", async (req, res) => {
  try {
    const { title, body, data } = req.body ?? {};
    if (tokens.size === 0) return res.status(400).json({ ok: false, error: "no tokens registered" });

    // FCM data payload는 값이 문자열이어야 안전
    const safeData = {};
    if (data && typeof data === "object") {
      for (const [k, v] of Object.entries(data)) safeData[k] = String(v);
    }

    const message = {
      tokens: Array.from(tokens),
      notification: {
        title: title ?? "Test Push",
        body: body ?? "Hello from Express",
      },
      data: safeData,
      // iOS 옵션(포그라운드/백그라운드 모두 안정적으로)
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
      // Android 옵션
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

    // 실패 토큰 정리(테스트용으로 간단 처리)
    const failed = [];
    result.responses.forEach((r, idx) => {
      if (!r.success) failed.push({ token: message.tokens[idx], error: r.error?.message });
    });

    // "등록 해제" 류 에러면 토큰 제거(대충 처리)
    for (const f of failed) {
      if (f.error?.includes("registration-token-not-registered")) tokens.delete(f.token);
    }

    return res.json({
      ok: true,
      successCount: result.successCount,
      failureCount: result.failureCount,
      failed,
      remainingTokenCount: tokens.size,
    });
  } catch (e) {
    return res.status(500).json({ ok: false, error: String(e) });
  }
});

app.listen(3000, "0.0.0.0", () => console.log("FCM test server listening on http://localhost:3000"));
