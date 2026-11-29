import { initializeApp } from "https://www.gstatic.com/firebasejs/10.14.1/firebase-app.js";
import {
  getAuth,
  onAuthStateChanged,
  signInWithEmailAndPassword,
  createUserWithEmailAndPassword,
  updateProfile,
  sendPasswordResetEmail,
  signOut,
} from "https://www.gstatic.com/firebasejs/10.14.1/firebase-auth.js";
import {
  getFirestore,
  collection,
  addDoc,
  setDoc,
  doc,
  getDocs,
  query,
  orderBy,
  limit,
  onSnapshot,
  serverTimestamp,
} from "https://www.gstatic.com/firebasejs/10.14.1/firebase-firestore.js";
import {
  HandLandmarker,
  FilesetResolver,
} from "https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14/vision_bundle.mjs";

import {
  IslClassifier,
  IslDebouncer,
  SentenceBuilder,
  normalizeTwoHands,
} from "/isl_engine.js";

const firebaseConfig = {
  projectId: "handspeak-isl",
  appId: "1:102337450458:web:e9292469f3b5c962e2f0e3",
  storageBucket: "handspeak-isl.firebasestorage.app",
  apiKey: "AIzaSyDQDJRazegJhRK-1bm3rYeaI8YXH7qTO5I",
  authDomain: "handspeak-isl.firebaseapp.com",
  messagingSenderId: "102337450458",
};

const app = initializeApp(firebaseConfig);
const auth = getAuth(app);
const db = getFirestore(app);

// Core ISL state
const classifier = new IslClassifier();
const debouncer = new IslDebouncer(8, 2200);
const sentenceBuilder = new SentenceBuilder(30);

let currentUser = null;
let unsubscribeMessages = null;
let handLandmarker = null;
let webcamStream = null;
let cameraRunning = false;
let rafId = null;
let lastVideoTime = -1;
let latestHands = [];
let dictionaryData = [];

const HAND_CONNECTIONS = [
  [0,1],[1,2],[2,3],[3,4],
  [0,5],[5,6],[6,7],[7,8],
  [5,9],[9,10],[10,11],[11,12],
  [9,13],[13,14],[14,15],[15,16],
  [13,17],[17,18],[18,19],[19,20],[0,17],
];

// DOM elements
const authView = document.getElementById("authView");
const appView = document.getElementById("appView");
const dictBtn = document.getElementById("dictBtn");
const signOutBtn = document.getElementById("signOutBtn");
const authTitle = document.getElementById("authTitle");
const authSub = document.getElementById("authSub");
const authError = document.getElementById("authError");
const authForm = document.getElementById("authForm");
const nameField = document.getElementById("nameField");
const nameInput = document.getElementById("nameInput");
const emailInput = document.getElementById("emailInput");
const passInput = document.getElementById("passInput");
const authSubmitBtn = document.getElementById("authSubmitBtn");
const toggleAuthModeBtn = document.getElementById("toggleAuthModeBtn");
const forgotPassBtn = document.getElementById("forgotPassBtn");

const userBadge = document.getElementById("userBadge");
const camStatus = document.getElementById("camStatus");
const videoEl = document.getElementById("webcam");
const canvasEl = document.getElementById("overlay");
const ctx = canvasEl.getContext("2d");
const camPlaceholder = document.getElementById("camPlaceholder");
const detectedText = document.getElementById("detectedText");
const detectedMeta = document.getElementById("detectedMeta");
const holdBar = document.getElementById("holdBar");
const camBtn = document.getElementById("camBtn");
const autoSpeakChk = document.getElementById("autoSpeakChk");
const muteChk = document.getElementById("muteChk");
const customSignInput = document.getElementById("customSignInput");
const saveSignBtn = document.getElementById("saveSignBtn");
const transcriptEl = document.getElementById("transcript");
const sentenceText = document.getElementById("sentenceText");
const speakSentenceBtn = document.getElementById("speakSentenceBtn");
const undoWordBtn = document.getElementById("undoWordBtn");
const clearSentenceBtn = document.getElementById("clearSentenceBtn");
const sttBtn = document.getElementById("sttBtn");
const sttStatus = document.getElementById("sttStatus");
const manualTextInput = document.getElementById("manualTextInput");
const manualSendBtn = document.getElementById("manualSendBtn");

const dictModal = document.getElementById("dictModal");
const closeDictBtn = document.getElementById("closeDictBtn");
const dictSearch = document.getElementById("dictSearch");
const dictList = document.getElementById("dictList");

let isSignUp = false;

// ── Auth UI ──────────────────────────────────────────────────────────────────
function showAuthError(msg) {
  if (!msg) {
    authError.classList.add("hidden");
    authError.textContent = "";
  } else {
    authError.classList.remove("hidden");
    authError.textContent = msg;
  }
}

toggleAuthModeBtn.addEventListener("click", () => {
  isSignUp = !isSignUp;
  showAuthError("");
  nameField.classList.toggle("hidden", !isSignUp);
  authTitle.textContent = isSignUp ? "Create Account" : "Sign In";
  authSub.textContent = isSignUp
    ? "Create an account to save custom ISL signs & history."
    : "Sign in to use Indian Sign Language recognition & sync your custom signs.";
  authSubmitBtn.textContent = isSignUp ? "Create Account" : "Sign In";
  toggleAuthModeBtn.textContent = isSignUp ? "Already have an account? Sign In" : "Create an account";
});

forgotPassBtn.addEventListener("click", async () => {
  const email = emailInput.value.trim();
  if (!email || !email.includes("@")) {
    showAuthError("Enter your email address above first.");
    return;
  }
  try {
    await sendPasswordResetEmail(auth, email);
    showAuthError("");
    alert(`Password reset email sent to ${email}`);
  } catch (err) {
    showAuthError(err.message);
  }
});

authForm.addEventListener("submit", async (e) => {
  e.preventDefault();
  showAuthError("");
  authSubmitBtn.disabled = true;
  try {
    const email = emailInput.value.trim();
    const pass = passInput.value;
    if (isSignUp) {
      const name = nameInput.value.trim() || "User";
      const cred = await createUserWithEmailAndPassword(auth, email, pass);
      await updateProfile(cred.user, { displayName: name });
      await setDoc(
        doc(db, "users", cred.user.uid),
        { email, displayName: name, updatedAt: serverTimestamp() },
        { merge: true }
      );
    } else {
      await signInWithEmailAndPassword(auth, email, pass);
    }
  } catch (err) {
    showAuthError(err.message.replace("Firebase: ", ""));
  } finally {
    authSubmitBtn.disabled = false;
  }
});

signOutBtn.addEventListener("click", async () => {
  stopCamera();
  await signOut(auth);
});

onAuthStateChanged(auth, async (user) => {
  currentUser = user;
  if (unsubscribeMessages) {
    unsubscribeMessages();
    unsubscribeMessages = null;
  }

  if (user) {
    authView.classList.add("hidden");
    appView.classList.remove("hidden");
    dictBtn.classList.remove("hidden");
    signOutBtn.classList.remove("hidden");
    userBadge.textContent = user.displayName || user.email || "Signed In";
    await loadUserCustomSigns(user.uid);
    subscribeMessages(user.uid);
  } else {
    stopCamera();
    appView.classList.add("hidden");
    dictBtn.classList.add("hidden");
    signOutBtn.classList.add("hidden");
    authView.classList.remove("hidden");
    transcriptEl.innerHTML = "";
  }
});

// ── Firestore Sync ───────────────────────────────────────────────────────────
async function loadUserCustomSigns(uid) {
  try {
    const snap = await getDocs(collection(db, "users", uid, "custom_isl_signs"));
    const map = {};
    snap.forEach((d) => {
      const data = d.data();
      if (data.label && Array.isArray(data.features)) {
        if (!map[data.label]) map[data.label] = [];
        map[data.label].push(data.features.map(Number));
      }
    });
    classifier.setCustomSigns(map);
  } catch (_) {}
}

function subscribeMessages(uid) {
  const q = query(
    collection(db, "users", uid, "messages"),
    orderBy("createdAt", "desc"),
    limit(40)
  );
  unsubscribeMessages = onSnapshot(
    q,
    { includeMetadataChanges: true },
    (snap) => {
      const items = [];
      snap.forEach((d) => items.push(d.data()));
      items.reverse();
      transcriptEl.innerHTML = "";
      if (items.length === 0) {
        addLocalMessage("system", "No messages yet. Start the camera or speak to begin.");
        return;
      }
      for (const item of items) {
        const cls = item.speaker === "VOICE" ? "voice" : "sign";
        addLocalMessage(cls, `[${item.speaker}] ${item.text}`);
      }
    },
    (err) => {
      addLocalMessage("system", `Cloud sync error: ${err.message}`);
    }
  );
}

function addLocalMessage(type, text) {
  const div = document.createElement("div");
  div.className = `msg ${type}`;
  div.textContent = text;
  transcriptEl.appendChild(div);
  transcriptEl.scrollTop = transcriptEl.scrollHeight;
}

async function logCloudMessage(speaker, text) {
  const cls = speaker === "VOICE" ? "voice" : "sign";
  // Always show immediately in UI even if Firestore is offline or slow
  addLocalMessage(cls, `[${speaker}] ${text}`);
  if (!currentUser) return;
  try {
    await addDoc(collection(db, "users", currentUser.uid, "messages"), {
      speaker,
      text,
      createdAt: serverTimestamp(),
    });
  } catch (err) {
    addLocalMessage("system", `Saved locally (Firestore: ${err.code || err.message})`);
  }
}

// ── Speech (TTS & STT) ───────────────────────────────────────────────────────
function speak(text) {
  const cleaned = (text || "").trim();
  if (!cleaned || muteChk.checked || !("speechSynthesis" in window)) return;
  window.speechSynthesis.cancel();
  window.speechSynthesis.resume();
  const utter = new SpeechSynthesisUtterance(cleaned);
  utter.lang = "en-IN";
  utter.rate = 0.98;
  window.speechSynthesis.speak(utter);
}

muteChk.addEventListener("change", () => {
  if (muteChk.checked && "speechSynthesis" in window) {
    window.speechSynthesis.cancel();
  }
});

const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
let recognition = null;
let listening = false;
let shouldKeepListening = false;
let sttLang = "en-IN";

const spokenIslBox = document.getElementById("spokenIslBox");
const spokenIslCards = document.getElementById("spokenIslCards");
const spokenIslDesc = document.getElementById("spokenIslDesc");

let practiceTargetPhrase = "";
let practiceSteps = [];
let practiceIndex = 0;

function renderPracticeSteps() {
  spokenIslCards.innerHTML = "";
  practiceSteps.forEach((step, idx) => {
    const isDone = idx < practiceIndex;
    const isActive = idx === practiceIndex;
    const card = document.createElement("div");
    card.className = `isl-step-card${isDone ? " done" : ""}${isActive ? " active" : ""}`;
    card.innerHTML = `
      <div class="isl-step-head">
        <span class="isl-step-num">${isDone ? "✓ Done" : `Step ${idx + 1}`}</span>
        <span class="isl-step-word">${step.code}</span>
        <span class="isl-step-hands">${step.hands}</span>
      </div>
      <div class="isl-step-how">${step.how}</div>
    `;
    card.addEventListener("click", () => {
      spokenIslDesc.textContent = `Step ${idx + 1} (${step.code}): ${step.how}`;
    });
    spokenIslCards.appendChild(card);
  });

  if (practiceIndex < practiceSteps.length) {
    const cur = practiceSteps[practiceIndex];
    spokenIslDesc.textContent = `Next: Step ${practiceIndex + 1} (${cur.code}) — ${cur.how}`;
  } else if (practiceSteps.length > 0) {
    spokenIslDesc.textContent = `✓ All steps completed! Whole phrase: "${practiceTargetPhrase}"`;
  }
}

const EASY_ISL_HOWTO = {
  A: "2 Hands: Both Thumbs UP, touch thumb tips together.",
  B: "2 Hands: Both hands make an 'O' circle (Thumb + Index), hold side-by-side.",
  C: "1 Hand: Curve Thumb + Index into a 'C' shape (other 3 fingers closed).",
  D: "2 Hands: Left Index UP, Right Thumb + Index 'L' touching left fingertip.",
  E: "2 Hands: Both Index fingers UP, touch their tips together.",
  F: "2 Hands: Both hands show Index + Middle (2 fingers), cross them close.",
  G: "2 Hands: Both hands in Closed Fists, hold together.",
  H: "2 Hands: One Open Palm (5 fingers) + one Flat Palm (4 fingers, thumb tucked).",
  I: "1 Hand: Only Index finger UP (other fingers closed).",
  J: "2 Hands: One Index finger UP + other Open Palm (5 fingers) apart.",
  K: "2 Hands: One Index finger UP + other Thumb + Index 'L' apart.",
  L: "1 Hand: Thumb + Index UP in an 'L' shape (other 3 closed).",
  M: "2 Hands: Three fingers (Index+Middle+Ring) + other Open Palm (5 fingers).",
  N: "2 Hands: Two fingers (Index+Middle) + other Open Palm (5 fingers).",
  O: "1 Hand: Touch Thumb tip to Index tip to make an 'O' (other 3 closed).",
  P: "2 Hands: One hand 'O' circle + other hand Index finger UP.",
  Q: "2 Hands: One hand 'O' circle + other hand Closed Fist.",
  R: "2 Hands: Touch one Index fingertip to the center of the other Open Palm.",
  S: "2 Hands: Both Pinky fingers UP (other fingers closed).",
  T: "2 Hands: Touch one Index fingertip to the base of the other 'L' Index.",
  U: "2 Hands: Both hands show Index + Middle (2 fingers) side-by-side.",
  V: "1 Hand: Index + Middle fingers UP in a 'V' (Peace sign).",
  W: "2 Hands: Both Open Palms (5 fingers) held slightly apart.",
  X: "2 Hands: Both Index fingers UP, held crossed/apart.",
  Y: "2 Hands: One Index UP + other Thumb & Pinky UP.",
  Z: "2 Hands: Both 4-finger Flat Palms (thumb tucked) angled together.",
  HELLO: "1 Hand: Open Palm with all 5 fingers UP.",
  NAMASTE: "2 Hands: Both Open Palms pressed together (fingertips touching).",
  "THANK YOU": "1 Hand: Thumb + Index + Middle + Ring UP (Pinky tucked).",
  PLEASE: "1 Hand: Index + Pinky UP (rock/horns shape).",
  SORRY: "1 Hand: Only Pinky finger UP.",
  HELP: "2 Hands: One Closed Fist + one Open Palm (5 fingers).",
  DOCTOR: "2 Hands: Two fingers (Index+Middle) touching other hand's wrist.",
  STOP: "1 Hand: Four fingers UP with Thumb tucked in.",
  WATER: "1 Hand: Index + Middle + Ring UP (3 middle fingers).",
  FOOD: "1 Hand: Thumb + Index + Middle UP.",
  "CALL ME": "1 Hand: Thumb + Pinky UP (phone shape).",
  "I LOVE YOU": "1 Hand: Thumb + Index + Pinky UP.",
  YES: "1 Hand: Thumbs UP (only Thumb out).",
  "THUMBS DOWN": "1 Hand: Thumb pointing DOWN.",
  NO: "1 Hand: Closed Fist (all fingers closed).",
};

async function showPossibleGesturesForSpeech(spokenText) {
  await loadDictionary();
  const raw = (spokenText || "").trim();
  if (!raw) return;

  const upper = raw.toUpperCase().replace(/[^A-Z0-9\s]/g, " ");
  const words = upper.split(/\s+/).filter(Boolean);
  if (words.length === 0) return;

  const steps = [];

  // 1. Check user's custom saved signs first (case-insensitive)
  const customKeys = Object.keys(classifier.customSigns || {});
  const matchedCustom = customKeys.find((k) => upper.includes(k.toUpperCase()));
  if (matchedCustom) {
    steps.push({
      code: matchedCustom,
      hands: "Custom",
      how: "Use your saved custom hand pose for this sign.",
    });
  }

  // 2. Check multi-word official phrases
  let remaining = upper;
  for (const phrase of ["THANK YOU", "I LOVE YOU", "CALL ME", "THUMBS DOWN"]) {
    if (remaining.includes(phrase)) {
      const sign = dictionaryData.find((s) => s.code === phrase);
      steps.push({
        code: phrase,
        hands: `${sign ? sign.hands : 1}H`,
        how: EASY_ISL_HOWTO[phrase] || (sign ? sign.description : ""),
      });
      remaining = remaining.replaceAll(phrase, " ");
    }
  }

  // 3. Match individual words or spell letter-by-letter so user can reproduce exact text
  for (const w of remaining.split(/\s+/).filter(Boolean)) {
    const exact = dictionaryData.find((s) => s.code === w);
    if (exact) {
      steps.push({
        code: exact.code,
        hands: `${exact.hands}H`,
        how: EASY_ISL_HOWTO[exact.code] || exact.description,
      });
    } else {
      for (const ch of w.slice(0, 10)) {
        const letter = dictionaryData.find((s) => s.code === ch);
        if (letter) {
          steps.push({
            code: letter.code,
            hands: `${letter.hands}H`,
            how: EASY_ISL_HOWTO[letter.code] || letter.description,
          });
        }
      }
    }
  }

  if (steps.length === 0) return;

  practiceTargetPhrase = raw;
  practiceSteps = steps.slice(0, 12);
  practiceIndex = 0;

  spokenIslBox.classList.remove("hidden");
  renderPracticeSteps();
}

function setSttButtonIdle(statusMsg = "Mic idle") {
  listening = false;
  sttBtn.textContent = "🎙 Voice → Text (Listen)";
  sttBtn.classList.remove("btn-danger");
  sttBtn.classList.add("btn-blue");
  sttStatus.textContent = statusMsg;
}

sttBtn.addEventListener("click", () => {
  if (!SpeechRec) {
    setSttButtonIdle("Unsupported in this browser (use Chrome/Edge or type below)");
    return;
  }
  if (shouldKeepListening && recognition) {
    shouldKeepListening = false;
    recognition.stop();
    setSttButtonIdle("Mic stopped");
    return;
  }

  shouldKeepListening = true;
  startContinuousRecognition();
});

function startContinuousRecognition() {
  if (!shouldKeepListening) return;
  recognition = new SpeechRec();
  recognition.lang = sttLang;
  recognition.continuous = true;
  recognition.interimResults = true;
  recognition.maxAlternatives = 1;

  recognition.onstart = () => {
    listening = true;
    sttBtn.textContent = "⏹ Stop Listening";
    sttBtn.classList.remove("btn-blue");
    sttBtn.classList.add("btn-danger");
    sttStatus.textContent = `Listening (${sttLang})... speak now`;
  };

  recognition.onresult = async (event) => {
    let interimText = "";
    for (let i = event.resultIndex; i < event.results.length; i++) {
      const res = event.results[i];
      const text = (res[0]?.transcript || "").trim();
      if (!text) continue;
      if (res.isFinal) {
        sttStatus.textContent = `Heard: "${text}"`;
        sentenceBuilder.addWord(text);
        refreshSentence();
        await showPossibleGesturesForSpeech(text);
        await logCloudMessage("VOICE", text);
      } else {
        interimText += (interimText ? " " : "") + text;
      }
    }
    if (interimText) {
      sttStatus.textContent = `Hearing: "${interimText}"`;
      sentenceText.textContent = interimText;
      showPossibleGesturesForSpeech(interimText);
    }
  };

  recognition.onerror = (event) => {
    const err = event.error || "unknown";
    if (err === "language-not-supported" && sttLang !== "en-US") {
      sttLang = "en-US";
      sttStatus.textContent = "Switching to en-US...";
      return;
    }
    if (err === "no-speech") {
      sttStatus.textContent = "Listening... (no speech detected yet)";
      return;
    }
    if (err === "not-allowed" || err === "service-not-allowed") {
      shouldKeepListening = false;
      setSttButtonIdle("Mic permission denied");
      return;
    }
    if (err === "audio-capture") {
      shouldKeepListening = false;
      setSttButtonIdle("No microphone detected");
      return;
    }
    if (err === "network") {
      shouldKeepListening = false;
      setSttButtonIdle("Browser speech service blocked/offline — use Chrome or type below");
      return;
    }
    shouldKeepListening = false;
    setSttButtonIdle(`Speech error: ${err}`);
  };

  recognition.onend = () => {
    listening = false;
    if (shouldKeepListening) {
      setTimeout(() => {
        if (shouldKeepListening) startContinuousRecognition();
      }, 250);
    } else if (sttBtn.classList.contains("btn-danger")) {
      setSttButtonIdle("Mic stopped");
    }
  };

  try {
    recognition.start();
  } catch (err) {
    shouldKeepListening = false;
    setSttButtonIdle(`Cannot start mic: ${err.message}`);
  }
}

async function handleManualText() {
  const txt = manualTextInput.value.trim();
  if (!txt) return;
  manualTextInput.value = "";
  sentenceBuilder.addWord(txt);
  refreshSentence();
  await showPossibleGesturesForSpeech(txt);
  await logCloudMessage("VOICE", txt);
  speak(txt);
}

manualSendBtn.addEventListener("click", handleManualText);
manualTextInput.addEventListener("input", () => {
  const txt = manualTextInput.value.trim();
  if (txt) showPossibleGesturesForSpeech(txt);
});
manualTextInput.addEventListener("keydown", (e) => {
  if (e.key === "Enter") handleManualText();
});

// ── Sentence Builder & Quick Phrases ─────────────────────────────────────────
function refreshSentence() {
  sentenceText.textContent = sentenceBuilder.text || "Signs will build a sentence here...";
}

speakSentenceBtn.addEventListener("click", () => {
  if (sentenceBuilder.text) speak(sentenceBuilder.text);
});
undoWordBtn.addEventListener("click", () => {
  sentenceBuilder.popWord();
  refreshSentence();
});
clearSentenceBtn.addEventListener("click", () => {
  sentenceBuilder.clear();
  refreshSentence();
});

document.querySelectorAll(".quick-phrase").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const phrase = btn.textContent.trim();
    speak(phrase);
    await logCloudMessage("QUICK", phrase);
  });
});

// ── MediaPipe 2-Hand Camera & Detection ──────────────────────────────────────
async function ensureLandmarker() {
  if (handLandmarker) return handLandmarker;
  camStatus.textContent = "Loading Vision Model...";
  const vision = await FilesetResolver.forVisionTasks(
    "https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14/wasm"
  );
  handLandmarker = await HandLandmarker.createFromOptions(vision, {
    baseOptions: {
      modelAssetPath:
        "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task",
      delegate: "GPU",
    },
    runningMode: "VIDEO",
    numHands: 2,
    minHandDetectionConfidence: 0.6,
    minTrackingConfidence: 0.6,
  });
  return handLandmarker;
}

camBtn.addEventListener("click", () => {
  if (cameraRunning) stopCamera();
  else startCamera();
});

async function startCamera() {
  camBtn.disabled = true;
  try {
    await ensureLandmarker();
    webcamStream = await navigator.mediaDevices.getUserMedia({
      video: { facingMode: "user", width: { ideal: 640 }, height: { ideal: 480 } },
      audio: false,
    });
    videoEl.srcObject = webcamStream;
    await videoEl.play();
    canvasEl.width = videoEl.videoWidth || 640;
    canvasEl.height = videoEl.videoHeight || 480;
    camPlaceholder.classList.add("hidden");
    cameraRunning = true;
    camBtn.textContent = "Stop Camera";
    camBtn.classList.remove("btn-primary");
    camBtn.classList.add("btn-danger");
    camStatus.textContent = "Camera Live";
    camStatus.classList.add("live");
    debouncer.reset();
    lastVideoTime = -1;
    detectLoop();
  } catch (err) {
    alert(`Unable to start camera: ${err.message}`);
    camStatus.textContent = "Camera Off";
  } finally {
    camBtn.disabled = false;
  }
}

function stopCamera() {
  cameraRunning = false;
  if (rafId) cancelAnimationFrame(rafId);
  rafId = null;
  if (webcamStream) {
    webcamStream.getTracks().forEach((t) => t.stop());
    webcamStream = null;
  }
  videoEl.srcObject = null;
  ctx.clearRect(0, 0, canvasEl.width, canvasEl.height);
  camPlaceholder.classList.remove("hidden");
  camBtn.textContent = "Start ISL Camera";
  camBtn.classList.remove("btn-danger");
  camBtn.classList.add("btn-primary");
  camStatus.textContent = "Camera Off";
  camStatus.classList.remove("live");
  detectedText.textContent = "Detected: —";
  detectedMeta.textContent = "0H • ready";
  holdBar.style.width = "0%";
  latestHands = [];
  debouncer.reset();
}

function drawLandmarks(landmarksList) {
  ctx.clearRect(0, 0, canvasEl.width, canvasEl.height);
  const w = canvasEl.width;
  const h = canvasEl.height;

  for (const lm of landmarksList) {
    ctx.strokeStyle = "#14b8a6";
    ctx.lineWidth = 2.5;
    for (const [a, b] of HAND_CONNECTIONS) {
      ctx.beginPath();
      ctx.moveTo(lm[a].x * w, lm[a].y * h);
      ctx.lineTo(lm[b].x * w, lm[b].y * h);
      ctx.stroke();
    }
    ctx.fillStyle = "#f8fafc";
    for (const pt of lm) {
      ctx.beginPath();
      ctx.arc(pt.x * w, pt.y * h, 3.5, 0, Math.PI * 2);
      ctx.fill();
    }
  }
}

async function detectLoop() {
  if (!cameraRunning || !handLandmarker) return;

  if (videoEl.currentTime !== lastVideoTime && videoEl.readyState >= 2) {
    lastVideoTime = videoEl.currentTime;
    const result = handLandmarker.detectForVideo(videoEl, performance.now());
    const hands = result.landmarks || [];
    latestHands = hands;

    drawLandmarks(hands);

    const pred = classifier.classify(hands);
    detectedText.textContent = `Detected: ${pred.label}`;
    detectedMeta.textContent = `${pred.handsDetected}H • ${pred.source}`;

    const triggered = debouncer.update(pred.label);
    holdBar.style.width = `${Math.round(debouncer.progress * 100)}%`;

    if (triggered) {
      if (practiceSteps.length > 0 && practiceIndex < practiceSteps.length) {
        const expected = practiceSteps[practiceIndex].code.toUpperCase();
        if (triggered.toUpperCase() === expected) {
          practiceIndex += 1;
          renderPracticeSteps();
          if (practiceIndex >= practiceSteps.length) {
            const completed = practiceTargetPhrase;
            sentenceBuilder.addWord(completed);
            refreshSentence();
            if (autoSpeakChk.checked) speak(completed);
            logCloudMessage("SIGN", completed);
          } else if (autoSpeakChk.checked) {
            speak(triggered);
          }
        } else {
          detectedMeta.textContent = `Got ${triggered} • Need ${expected} (Step ${practiceIndex + 1})`;
        }
      } else {
        sentenceBuilder.addWord(triggered);
        refreshSentence();
        if (autoSpeakChk.checked) speak(triggered);
        logCloudMessage("SIGN", triggered);
      }
    }
  }

  rafId = requestAnimationFrame(detectLoop);
}

// ── Custom Gesture Trainer ───────────────────────────────────────────────────
saveSignBtn.addEventListener("click", async () => {
  const label = customSignInput.value.trim();
  if (!label) {
    alert("Enter a custom sign name first.");
    return;
  }
  if (!latestHands || latestHands.length === 0) {
    alert("Show your hand(s) clearly in the camera first.");
    return;
  }

  const vec126 = normalizeTwoHands(latestHands);
  classifier.addCustomSignSample(label, vec126);
  debouncer.reset();
  customSignInput.value = "";
  detectedText.textContent = `Saved "${label}"! Show it again to speak.`;

  if (currentUser) {
    try {
      await addDoc(collection(db, "users", currentUser.uid, "custom_isl_signs"), {
        label,
        features: vec126,
        createdAt: serverTimestamp(),
      });
    } catch (_) {}
  }
});

// ── Official ISL Dictionary Modal ────────────────────────────────────────────
async function loadDictionary() {
  if (dictionaryData.length > 0) return;
  const res = await fetch("/isl_dictionary.json");
  const json = await res.json();
  dictionaryData = json.signs || [];
}

function renderDictionary(filterText = "") {
  const q = filterText.trim().toLowerCase();
  const list = dictionaryData.filter(
    (s) =>
      !q ||
      s.code.toLowerCase().includes(q) ||
      s.description.toLowerCase().includes(q) ||
      s.category.toLowerCase().includes(q)
  );
  dictList.innerHTML = "";
  for (const s of list) {
    const row = document.createElement("div");
    row.className = "dict-item";
    row.innerHTML = `
      <div class="dict-badge">${s.hands}H</div>
      <div>
        <strong>${s.code}</strong> <span style="color:#94a3b8;font-size:0.82rem;">• ${s.category}</span>
        <div style="color:#cbd5e1;font-size:0.88rem;">${s.description}</div>
      </div>
    `;
    dictList.appendChild(row);
  }
}

dictBtn.addEventListener("click", async () => {
  await loadDictionary();
  renderDictionary(dictSearch.value);
  dictModal.classList.remove("hidden");
});

closeDictBtn.addEventListener("click", () => dictModal.classList.add("hidden"));
dictModal.addEventListener("click", (e) => {
  if (e.target === dictModal) dictModal.classList.add("hidden");
});
dictSearch.addEventListener("input", () => renderDictionary(dictSearch.value));
