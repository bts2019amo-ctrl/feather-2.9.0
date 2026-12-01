import crypto from "node:crypto";
import fs from "node:fs/promises";
import { createReadStream } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import dotenv from "dotenv";
import express from "express";
import rateLimit from "express-rate-limit";
import helmet from "helmet";
import multer from "multer";
import bplistParser from "bplist-parser";
import plist from "plist";
import yauzl from "yauzl";

dotenv.config();

const thisFile = fileURLToPath(import.meta.url);
const appRoot = path.resolve(path.dirname(thisFile), "..");
const dataDir = path.resolve(process.env.DATA_DIR || path.join(appRoot, "data"));
const stagingDir = path.join(dataDir, ".staging");
const manifestPath = path.join(dataDir, "latest.json");
const uploadToken = process.env.UPLOAD_TOKEN || "";
const maxUploadBytes = 450 * 1024 * 1024;
const port = Number(process.env.PORT || 10000);

if (uploadToken.length < 32) {
  throw new Error("UPLOAD_TOKEN must be set to a secret of at least 32 characters.");
}

await fs.mkdir(stagingDir, { recursive: true });

const upload = multer({
  storage: multer.diskStorage({
    destination: (_req, _file, callback) => callback(null, stagingDir),
    filename: (_req, _file, callback) => callback(null, `${crypto.randomUUID()}.upload`),
  }),
  limits: { fileSize: maxUploadBytes, files: 1, fields: 0 },
  fileFilter: (_req, file, callback) => {
    if (path.extname(file.originalname).toLowerCase() !== ".ipa") {
      callback(new Error("Envie um arquivo com extensão .ipa."));
      return;
    }
    callback(null, true);
  },
});

const app = express();
app.disable("x-powered-by");
app.set("trust proxy", 1);
app.use(helmet({
  contentSecurityPolicy: {
    directives: {
      ...helmet.contentSecurityPolicy.getDefaultDirectives(),
      "script-src": ["'self'"],
      "style-src": ["'self'", "https://fonts.googleapis.com"],
      "font-src": ["'self'", "https://fonts.gstatic.com", "data:"],
      "connect-src": ["'self'"],
    },
  },
  referrerPolicy: { policy: "no-referrer" },
}));
app.use(express.json({ limit: "32kb" }));
app.use(express.static(path.join(appRoot, "public"), { index: "index.html", maxAge: "1h" }));

function readLatestManifest() {
  return fs.readFile(manifestPath, "utf8")
    .then((value) => JSON.parse(value))
    .catch((error) => {
      if (error.code === "ENOENT") return null;
      throw error;
    });
}

function requireAdmin(req, res, next) {
  const supplied = (req.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const suppliedDigest = crypto.createHash("sha256").update(supplied).digest();
  const expectedDigest = crypto.createHash("sha256").update(uploadToken).digest();
  if (!supplied || !crypto.timingSafeEqual(suppliedDigest, expectedDigest)) {
    res.status(401).json({ error: "Token inválido." });
    return;
  }
  next();
}

function safeFileName(originalName) {
  const base = path.basename(originalName || "lopfinder.ipa");
  const clean = base.replace(/[^A-Za-z0-9._-]/g, "_").slice(0, 120);
  return clean.toLowerCase().endsWith(".ipa") ? clean : "lopfinder.ipa";
}

function listIPAEntries(ipaPath) {
  return new Promise((resolve, reject) => {
    yauzl.open(ipaPath, { lazyEntries: true, decodeStrings: true, validateEntrySizes: true }, (error, zip) => {
      if (error) return reject(error);
      const infoPaths = [];
      const profilePaths = new Set();
      let settled = false;
      const fail = (reason) => {
        if (settled) return;
        settled = true;
        try { zip.close(); } catch { /* already closed */ }
        reject(reason);
      };

      zip.on("error", fail);
      zip.on("entry", (entry) => {
        const infoMatch = /^Payload\/([^/]+\.app)\/Info\.plist$/.exec(entry.fileName);
        if (infoMatch) infoPaths.push({ appDirectory: infoMatch[1], entryName: entry.fileName });
        const profileMatch = /^Payload\/([^/]+\.app)\/embedded\.mobileprovision$/.exec(entry.fileName);
        if (profileMatch) profilePaths.add(profileMatch[1]);
        zip.readEntry();
      });
      zip.on("end", () => {
        if (settled) return;
        settled = true;
        const candidates = infoPaths.filter((item) => profilePaths.has(item.appDirectory));
        if (infoPaths.length !== 1 || profilePaths.size !== 1 || candidates.length !== 1) {
          reject(new Error("A IPA deve conter exatamente um app em Payload e um embedded.mobileprovision."));
          return;
        }
        resolve({
          ...candidates[0],
          profileEntryName: `Payload/${candidates[0].appDirectory}/embedded.mobileprovision`,
        });
      });
      zip.readEntry();
    });
  });
}

function readZipEntry(ipaPath, targetName, maxBytes = 2 * 1024 * 1024, label = "Arquivo") {
  return new Promise((resolve, reject) => {
    yauzl.open(ipaPath, { lazyEntries: true, decodeStrings: true, validateEntrySizes: true }, (error, zip) => {
      if (error) return reject(error);
      let settled = false;
      const finish = (callback, value) => {
        if (settled) return;
        settled = true;
        try { zip.close(); } catch { /* already closed */ }
        callback(value);
      };

      zip.on("error", (zipError) => finish(reject, zipError));
      zip.on("entry", (entry) => {
        if (entry.fileName !== targetName) {
          zip.readEntry();
          return;
        }
        if (entry.uncompressedSize > maxBytes) {
          finish(reject, new Error(`${label} da IPA é grande demais.`));
          return;
        }
        zip.openReadStream(entry, (streamError, stream) => {
          if (streamError) {
            finish(reject, streamError);
            return;
          }
          const chunks = [];
          let total = 0;
          stream.on("data", (chunk) => {
            total += chunk.length;
            if (total > maxBytes) {
              stream.destroy(new Error(`${label} da IPA é grande demais.`));
              return;
            }
            chunks.push(chunk);
          });
          stream.on("error", (readError) => finish(reject, readError));
          stream.on("end", () => finish(resolve, Buffer.concat(chunks)));
        });
      });
      zip.on("end", () => finish(reject, new Error(`${label} não encontrado na IPA.`)));
      zip.readEntry();
    });
  });
}

async function inspectIPA(ipaPath) {
  const entry = await listIPAEntries(ipaPath);
  const [infoData, profileData] = await Promise.all([
    readZipEntry(ipaPath, entry.entryName, 2 * 1024 * 1024, "Info.plist"),
    readZipEntry(ipaPath, entry.profileEntryName, 4 * 1024 * 1024, "Perfil mobileprovision"),
  ]);
  let info;
  try {
    info = bplistParser.parseBuffer(infoData)[0];
  } catch {
    info = plist.parse(infoData.toString("utf8"));
  }

  const bundleIdentifier = String(info?.CFBundleIdentifier || "").trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9.-]{1,254}$/.test(bundleIdentifier)) {
    throw new Error("O Bundle ID do aplicativo está ausente ou inválido.");
  }

  const xmlStart = profileData.indexOf(Buffer.from("<?xml"));
  if (xmlStart < 0) throw new Error("O perfil embedded.mobileprovision não contém um plist legível.");
  let profile;
  try {
    profile = plist.parse(profileData.subarray(xmlStart).toString("utf8"));
  } catch {
    throw new Error("Não foi possível ler o perfil de provisionamento da IPA.");
  }

  const expiration = profile?.ExpirationDate instanceof Date
    ? profile.ExpirationDate
    : new Date(profile?.ExpirationDate);
  const publicCertificates = profile?.DeveloperCertificates;
  if (!Number.isFinite(expiration.getTime()) || expiration <= new Date()) {
    throw new Error("O perfil de provisionamento está expirado ou sem validade legível.");
  }
  if (!Array.isArray(publicCertificates) || publicCertificates.length === 0) {
    throw new Error("O perfil não contém certificados públicos de desenvolvedor.");
  }
  const applicationIdentifier = String(profile?.Entitlements?.["application-identifier"] || "");
  const profileBundlePattern = applicationIdentifier.split(".").slice(1).join(".");
  const bundleMatchesProfile = profileBundlePattern === bundleIdentifier
    || profileBundlePattern === "*"
    || (profileBundlePattern.endsWith(".*") && bundleIdentifier.startsWith(profileBundlePattern.slice(0, -1)));
  if (!bundleMatchesProfile) {
    throw new Error("O Bundle ID do app não corresponde ao perfil de provisionamento.");
  }

  const appName = String(info.CFBundleDisplayName || info.CFBundleName || bundleIdentifier).trim().slice(0, 160);
  const appVersion = String(info.CFBundleShortVersionString || info.CFBundleVersion || "").trim().slice(0, 80);
  return { appName, appVersion, bundleIdentifier };
}

function hashFile(filePath) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash("sha256");
    const stream = createReadStream(filePath);
    stream.on("data", (chunk) => hash.update(chunk));
    stream.on("error", reject);
    stream.on("end", () => resolve(hash.digest("hex")));
  });
}

async function publishIPA(file, originalName) {
  const appInfo = await inspectIPA(file.path);
  const current = await readLatestManifest();
  if (current && current.bundleIdentifier !== appInfo.bundleIdentifier) {
    throw Object.assign(new Error(`Bundle ID diferente do app autorizado (${current.bundleIdentifier}).`), { status: 409 });
  }

  const sha256 = await hashFile(file.path);
  const destination = path.join(dataDir, `${sha256}.ipa`);
  try {
    await fs.access(destination);
    await fs.unlink(file.path);
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
    await fs.rename(file.path, destination);
  }

  const manifest = {
    appName: appInfo.appName,
    appVersion: appInfo.appVersion,
    bundleIdentifier: appInfo.bundleIdentifier,
    fileName: safeFileName(originalName),
    sizeBytes: file.size,
    sha256,
    updatedAt: new Date().toISOString(),
  };
  const tempManifest = path.join(dataDir, `.latest-${crypto.randomUUID()}.tmp`);
  await fs.writeFile(tempManifest, `${JSON.stringify(manifest, null, 2)}\n`, { mode: 0o600 });
  await fs.rename(tempManifest, manifestPath);

  if (current?.sha256 && current.sha256 !== sha256) {
    await fs.unlink(path.join(dataDir, `${current.sha256}.ipa`)).catch(() => {});
  }
  return manifest;
}

app.get("/healthz", (_req, res) => res.status(200).json({ ok: true }));

app.get("/api/latest", async (_req, res, next) => {
  try {
    const manifest = await readLatestManifest();
    if (!manifest) {
      res.status(404).set("Cache-Control", "no-store").json({ error: "Nenhuma IPA publicada." });
      return;
    }
    res.set("Cache-Control", "no-store").json(manifest);
  } catch (error) {
    next(error);
  }
});

app.get("/api/latest/ipa", async (_req, res, next) => {
  try {
    const manifest = await readLatestManifest();
    if (!manifest || !/^[a-f0-9]{64}$/.test(manifest.sha256 || "")) {
      res.status(404).set("Cache-Control", "no-store").json({ error: "Nenhuma IPA publicada." });
      return;
    }
    const ipaPath = path.join(dataDir, `${manifest.sha256}.ipa`);
    await fs.access(ipaPath);
    res.set({
      "Cache-Control": "no-store",
      "Content-Type": "application/octet-stream",
      "Content-Length": String(manifest.sizeBytes),
    });
    res.download(ipaPath, manifest.fileName, (error) => {
      if (error && !res.headersSent) next(error);
    });
  } catch (error) {
    if (error.code === "ENOENT") {
      res.status(404).set("Cache-Control", "no-store").json({ error: "IPA não encontrada." });
      return;
    }
    next(error);
  }
});

app.get("/api/ipa/:sha256", async (req, res, next) => {
  try {
    const requestedHash = String(req.params.sha256 || "").toLowerCase();
    if (!/^[a-f0-9]{64}$/.test(requestedHash)) {
      res.status(400).set("Cache-Control", "no-store").json({ error: "SHA-256 inválido." });
      return;
    }

    const manifest = await readLatestManifest();
    if (!manifest) {
      res.status(404).set("Cache-Control", "no-store").json({ error: "Nenhuma IPA publicada." });
      return;
    }
    if (manifest.sha256.toLowerCase() !== requestedHash) {
      res.status(409).set("Cache-Control", "no-store").json({ error: "A publicação mudou; consulte novamente o manifesto." });
      return;
    }

    const ipaPath = path.join(dataDir, `${requestedHash}.ipa`);
    const stream = createReadStream(ipaPath);
    stream.once("open", () => {
      res.status(200).set({
        "Cache-Control": "no-store",
        "Content-Length": String(manifest.sizeBytes),
        "Content-Type": "application/octet-stream",
      });
      res.attachment(manifest.fileName);
      stream.pipe(res);
    });
    stream.once("error", (error) => {
      if (res.headersSent) {
        res.destroy(error);
      } else if (error.code === "ENOENT") {
        res.status(409).set("Cache-Control", "no-store").json({ error: "A publicação mudou; consulte novamente o manifesto." });
      } else {
        next(error);
      }
    });
  } catch (error) {
    next(error);
  }
});

const uploadLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 10,
  standardHeaders: "draft-7",
  legacyHeaders: false,
});
const acceptIPA = upload.single("ipa");
let uploadInProgress = false;
function reserveSingleUpload(req, res, next) {
  if (uploadInProgress) {
    res.status(409).json({ error: "Já há um envio em andamento. Aguarde e tente novamente." });
    return;
  }
  uploadInProgress = true;
  let released = false;
  const release = () => {
    if (released) return;
    released = true;
    uploadInProgress = false;
  };
  res.once("finish", release);
  res.once("close", release);
  next();
}

app.post("/api/admin/upload", uploadLimiter, requireAdmin, reserveSingleUpload, (req, res, next) => {
  acceptIPA(req, res, async (uploadError) => {
    if (uploadError) {
      const status = uploadError.code === "LIMIT_FILE_SIZE" ? 413 : 400;
      res.status(status).json({ error: uploadError.message || "Não foi possível receber o arquivo." });
      return;
    }
    if (!req.file) {
      res.status(400).json({ error: "Escolha um arquivo IPA." });
      return;
    }

    try {
      const manifest = await publishIPA(req.file, req.file.originalname);
      res.status(201).json(manifest);
    } catch (error) {
      await fs.unlink(req.file.path).catch(() => {});
      if (error.status) {
        res.status(error.status).json({ error: error.message });
        return;
      }
      if (/ZIP|IPA|Bundle ID|perfil|certificado/i.test(error.message || "")) {
        res.status(422).json({ error: error.message });
        return;
      }
      next(error);
    }
  });
});

app.use((error, _req, res, _next) => {
  console.error("Request failed:", error?.message || "unknown error");
  if (res.headersSent) return;
  res.status(500).json({ error: "Erro interno ao processar a solicitação." });
});

app.listen(port, "0.0.0.0", () => {
  console.log(`Lopfinder Remote IPA listening on 0.0.0.0:${port}`);
});
