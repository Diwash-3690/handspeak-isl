// Official 2-Hand & 1-Hand Indian Sign Language (ISL) Landmark Engine for Web

export function normalizeSingleHand(landmarks) {
  if (!landmarks || landmarks.length < 21) {
    throw new Error(`Expected 21 landmarks, got ${landmarks ? landmarks.length : 0}`);
  }
  const wrist = landmarks[0];
  const midMcp = landmarks[9];
  const dx = midMcp.x - wrist.x;
  const dy = midMcp.y - wrist.y;
  const dz = (midMcp.z || 0) - (wrist.z || 0);
  let scale = Math.sqrt(dx * dx + dy * dy + dz * dz);
  if (scale < 1e-6) scale = 1.0;

  const out = [];
  for (let i = 0; i < 21; i++) {
    const pt = landmarks[i];
    out.push((pt.x - wrist.x) / scale);
    out.push((pt.y - wrist.y) / scale);
    out.push(((pt.z || 0) - (wrist.z || 0)) / scale);
  }
  return out;
}

export function normalizeTwoHands(hands) {
  const result = new Array(126).fill(0);
  const count = Math.min(2, hands.length);
  for (let h = 0; h < count; h++) {
    if (hands[h] && hands[h].length >= 21) {
      const vec = normalizeSingleHand(hands[h]);
      for (let i = 0; i < 63; i++) {
        result[h * 63 + i] = vec[i];
      }
    }
  }
  return result;
}

function cosineSimilarity(a, b) {
  const len = Math.min(a.length, b.length);
  let dot = 0, normA = 0, normB = 0;
  for (let i = 0; i < len; i++) {
    dot += a[i] * b[i];
    normA += a[i] * a[i];
    normB += b[i] * b[i];
  }
  if (normA < 1e-9 || normB < 1e-9) return 0;
  return dot / (Math.sqrt(normA) * Math.sqrt(normB));
}

function isZeroSlice(vec, start, length) {
  for (let i = start; i < start + length && i < vec.length; i++) {
    if (Math.abs(vec[i]) > 1e-6) return false;
  }
  return true;
}

function dist2D(a, b) {
  const dx = a.x - b.x;
  const dy = a.y - b.y;
  return Math.sqrt(dx * dx + dy * dy);
}

function eq(a, b) {
  return a.length === b.length && a.every((v, i) => v === b[i]);
}

export function extractFingerStates(lm) {
  if (!lm || lm.length < 21) return [0, 0, 0, 0, 0];
  const wrist = lm[0];
  const thumbOpen = dist2D(lm[4], lm[17]) > dist2D(lm[3], lm[17]) * 1.15 ? 1 : 0;
  const indexOpen = dist2D(lm[8], wrist) > dist2D(lm[6], wrist) * 1.05 ? 1 : 0;
  const middleOpen = dist2D(lm[12], wrist) > dist2D(lm[10], wrist) * 1.05 ? 1 : 0;
  const ringOpen = dist2D(lm[16], wrist) > dist2D(lm[14], wrist) * 1.05 ? 1 : 0;
  const pinkyOpen = dist2D(lm[20], wrist) > dist2D(lm[18], wrist) * 1.05 ? 1 : 0;
  return [thumbOpen, indexOpen, middleOpen, ringOpen, pinkyOpen];
}

export class IslClassifier {
  constructor(customSigns = {}, similarityThreshold = 0.88) {
    this.customSigns = customSigns;
    this.similarityThreshold = similarityThreshold;
  }

  setCustomSigns(signs) {
    this.customSigns = signs || {};
  }

  addCustomSignSample(label, vec126) {
    const cleaned = (label || "").trim();
    if (!cleaned || !vec126 || vec126.length !== 126) return;
    if (!this.customSigns[cleaned]) this.customSigns[cleaned] = [];
    this.customSigns[cleaned].push(vec126);
  }

  classify(hands) {
    if (!hands || hands.length === 0 || hands[0].length < 21) {
      return { label: "Unknown", confidence: 0, source: "unknown", handsDetected: 0 };
    }

    // 1. Custom gestures first
    const labels = Object.keys(this.customSigns);
    if (labels.length > 0) {
      const query = normalizeTwoHands(hands);
      const queryTwo = !isZeroSlice(query, 63, 63);
      let bestLabel = null;
      let bestSim = -1;

      for (const label of labels) {
        for (const sample of this.customSigns[label]) {
          if (!sample || sample.length !== 126) continue;
          const sampleTwo = !isZeroSlice(sample, 63, 63);
          if (queryTwo !== sampleTwo) continue;
          const sim = cosineSimilarity(query, sample);
          if (sim > bestSim) {
            bestSim = sim;
            bestLabel = label;
          }
        }
      }

      if (bestLabel && bestSim >= this.similarityThreshold) {
        return {
          label: bestLabel,
          confidence: Math.min(1, Math.max(0.5, bestSim)),
          source: "custom",
          handsDetected: hands.length,
        };
      }
    }

    // 2. Two-Handed Official ISL Rules
    if (hands.length >= 2 && hands[1].length >= 21) {
      const h1 = hands[0], h2 = hands[1];
      const f1 = extractFingerStates(h1);
      const f2 = extractFingerStates(h2);
      const palmScale = Math.max(dist2D(h1[0], h1[9]), 1e-4);
      const loop1 = dist2D(h1[4], h1[8]) < palmScale * 0.5;
      const loop2 = dist2D(h2[4], h2[8]) < palmScale * 0.5;

      if (eq(f1, [1, 0, 0, 0, 0]) && eq(f2, [1, 0, 0, 0, 0]) && dist2D(h1[4], h2[4]) < palmScale * 0.9) {
        return { label: "A", confidence: 0.9, source: "isl_rule", handsDetected: 2 };
      }
      if (loop1 && loop2) return { label: "B", confidence: 0.88, source: "isl_rule", handsDetected: 2 };
      if ((loop1 && eq(f2, [0, 1, 0, 0, 0])) || (loop2 && eq(f1, [0, 1, 0, 0, 0]))) {
        return { label: "P", confidence: 0.87, source: "isl_rule", handsDetected: 2 };
      }
      if ((loop1 && eq(f2, [0, 0, 0, 0, 0])) || (loop2 && eq(f1, [0, 0, 0, 0, 0]))) {
        return { label: "Q", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [1, 1, 1, 1, 1]) && eq(f2, [1, 1, 1, 1, 1])) {
        if (dist2D(h1[12], h2[12]) < palmScale * 0.9) {
          return { label: "NAMASTE", confidence: 0.91, source: "isl_rule", handsDetected: 2 };
        }
        return { label: "W", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [0, 1, 1, 1, 1]) && eq(f2, [0, 1, 1, 1, 1])) {
        return { label: "Z", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [1, 1, 1, 1, 1]) && eq(f2, [0, 1, 1, 1, 1])) || (eq(f2, [1, 1, 1, 1, 1]) && eq(f1, [0, 1, 1, 1, 1]))) {
        return { label: "H", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 0, 0, 0, 0]) && eq(f2, [1, 1, 1, 1, 1])) || (eq(f2, [0, 0, 0, 0, 0]) && eq(f1, [1, 1, 1, 1, 1]))) {
        return { label: "HELP", confidence: 0.89, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [0, 0, 0, 0, 0]) && eq(f2, [0, 0, 0, 0, 0])) {
        return { label: "G", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [0, 0, 0, 0, 1]) && eq(f2, [0, 0, 0, 0, 1])) {
        return { label: "S", confidence: 0.88, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [0, 1, 0, 0, 0]) && eq(f2, [0, 1, 0, 0, 0])) {
        if (dist2D(h1[8], h2[8]) < palmScale * 0.65) {
          return { label: "E", confidence: 0.88, source: "isl_rule", handsDetected: 2 };
        }
        return { label: "X", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if (eq(f1, [0, 1, 1, 0, 0]) && eq(f2, [0, 1, 1, 0, 0])) {
        if (dist2D(h1[6], h2[6]) < palmScale * 1.1) {
          return { label: "F", confidence: 0.87, source: "isl_rule", handsDetected: 2 };
        }
        return { label: "U", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 1, 0, 0, 0]) && eq(f2, [1, 1, 0, 0, 0])) || (eq(f2, [0, 1, 0, 0, 0]) && eq(f1, [1, 1, 0, 0, 0]))) {
        const idxHand = eq(f1, [0, 1, 0, 0, 0]) ? h1 : h2;
        const otherHand = idxHand === h1 ? h2 : h1;
        if (dist2D(idxHand[8], otherHand[8]) < palmScale * 0.85) return { label: "D", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
        if (dist2D(idxHand[8], otherHand[5]) < palmScale * 0.95) return { label: "T", confidence: 0.85, source: "isl_rule", handsDetected: 2 };
        return { label: "K", confidence: 0.84, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 1, 1, 1, 0]) && eq(f2, [1, 1, 1, 1, 1])) || (eq(f2, [0, 1, 1, 1, 0]) && eq(f1, [1, 1, 1, 1, 1]))) {
        return { label: "M", confidence: 0.87, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 1, 1, 0, 0]) && eq(f2, [1, 1, 1, 1, 1])) || (eq(f2, [0, 1, 1, 0, 0]) && eq(f1, [1, 1, 1, 1, 1]))) {
        const twoHand = eq(f1, [0, 1, 1, 0, 0]) ? h1 : h2;
        const palmHand = twoHand === h1 ? h2 : h1;
        if (dist2D(twoHand[8], palmHand[0]) < palmScale * 0.9) {
          return { label: "DOCTOR", confidence: 0.87, source: "isl_rule", handsDetected: 2 };
        }
        return { label: "N", confidence: 0.87, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 1, 0, 0, 0]) && eq(f2, [1, 1, 1, 1, 1])) || (eq(f2, [0, 1, 0, 0, 0]) && eq(f1, [1, 1, 1, 1, 1]))) {
        const idxHand = eq(f1, [0, 1, 0, 0, 0]) ? h1 : h2;
        const palmHand = idxHand === h1 ? h2 : h1;
        if (dist2D(idxHand[8], palmHand[9]) < palmScale * 0.95) {
          return { label: "R", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
        }
        return { label: "J", confidence: 0.85, source: "isl_rule", handsDetected: 2 };
      }
      if ((eq(f1, [0, 1, 0, 0, 0]) && eq(f2, [1, 0, 0, 0, 1])) || (eq(f2, [0, 1, 0, 0, 0]) && eq(f1, [1, 0, 0, 0, 1]))) {
        return { label: "Y", confidence: 0.86, source: "isl_rule", handsDetected: 2 };
      }
    }

    // 3. Single-Handed ISL Rules
    const h1 = hands[0];
    const f1 = extractFingerStates(h1);
    const palmScale = Math.max(dist2D(h1[0], h1[9]), 1e-4);
    const thumbIdxDist = dist2D(h1[4], h1[8]);

    if (thumbIdxDist < palmScale * 0.45 && f1[2] === 0 && f1[3] === 0) {
      return { label: "O", confidence: 0.86, source: "isl_rule", handsDetected: hands.length };
    }
    if (eq(f1, [1, 1, 0, 0, 0]) && thumbIdxDist >= palmScale * 0.45 && thumbIdxDist <= palmScale * 1.05) {
      return { label: "C", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };
    }
    if (eq(f1, [1, 0, 0, 0, 0])) {
      if (h1[4].y > h1[2].y + palmScale * 0.15) {
        return { label: "THUMBS DOWN", confidence: 0.88, source: "isl_rule", handsDetected: hands.length };
      }
      return { label: "YES", confidence: 0.88, source: "isl_rule", handsDetected: hands.length };
    }
    if (eq(f1, [0, 1, 1, 0, 0])) return { label: "V", confidence: 0.88, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 1, 0, 0, 0])) return { label: "L", confidence: 0.88, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 1, 0, 0, 0])) return { label: "I", confidence: 0.85, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 1, 1, 1, 1])) return { label: "HELLO", confidence: 0.85, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 1, 1, 1, 1])) return { label: "STOP", confidence: 0.85, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 0, 0, 0, 0])) return { label: "NO", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 1, 0, 0, 1])) return { label: "I LOVE YOU", confidence: 0.88, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 0, 0, 0, 1])) return { label: "CALL ME", confidence: 0.86, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 1, 1, 1, 0])) return { label: "WATER", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 1, 1, 1, 0])) return { label: "THANK YOU", confidence: 0.85, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [1, 1, 1, 0, 0])) return { label: "FOOD", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 1, 0, 0, 1])) return { label: "PLEASE", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };
    if (eq(f1, [0, 0, 0, 0, 1])) return { label: "SORRY", confidence: 0.84, source: "isl_rule", handsDetected: hands.length };

    return { label: "Unknown", confidence: 0, source: "unknown", handsDetected: hands.length };
  }
}

export class IslDebouncer {
  constructor(holdFrames = 8, cooldownMs = 2200) {
    this.holdFrames = holdFrames;
    this.cooldownMs = cooldownMs;
    this.candidate = null;
    this.holdCount = 0;
    this.lastTriggered = null;
    this.lastTriggeredAt = 0;
  }

  get progress() {
    return Math.min(1, this.holdCount / this.holdFrames);
  }

  reset() {
    this.candidate = null;
    this.holdCount = 0;
  }

  update(label, nowMs = Date.now()) {
    if (!label || label === "Unknown") {
      this.reset();
      return null;
    }
    if (this.lastTriggered === label && nowMs - this.lastTriggeredAt < this.cooldownMs) {
      this.holdCount = 0;
      return null;
    }
    if (label === this.candidate) {
      this.holdCount += 1;
    } else {
      this.candidate = label;
      this.holdCount = 1;
    }
    if (this.holdCount < this.holdFrames) return null;

    this.lastTriggered = label;
    this.lastTriggeredAt = nowMs;
    this.holdCount = 0;
    return label;
  }
}

export class SentenceBuilder {
  constructor(maxWords = 30) {
    this.maxWords = maxWords;
    this.words = [];
  }

  addWord(word) {
    const cleaned = (word || "").trim();
    if (!cleaned) return false;
    if (this.words.length > 0 && this.words[this.words.length - 1].toLowerCase() === cleaned.toLowerCase()) {
      return false;
    }
    if (this.words.length >= this.maxWords) this.words.shift();
    this.words.push(cleaned);
    return true;
  }

  popWord() {
    return this.words.pop() || null;
  }

  clear() {
    this.words = [];
  }

  get text() {
    return this.words.join(" ");
  }
}
