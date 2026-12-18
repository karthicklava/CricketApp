import { initializeApp } from "https://www.gstatic.com/firebasejs/13.5.1/firebase-app.js";
import {
  initializeAuth, inMemoryPersistence, RecaptchaVerifier,
  signInWithPhoneNumber, signOut,
} from "https://www.gstatic.com/firebasejs/13.5.1/firebase-auth.js";
import { config } from "./config.js";

const $ = (id) => document.getElementById(id);
const status = $("status");
const send = $("send-code");
const expectedOrigin = config.origin;
const endpoint = new URL(config.deletionEndpoint);
if (location.origin !== expectedOrigin || endpoint.protocol !== "https:" ||
    endpoint.pathname !== "/functions/v1/account-deletion") {
  status.textContent = "Secure verification is unavailable on this address.";
  throw new Error("Unexpected deployment configuration");
}
$("environment").hidden = !config.staging;

const auth = initializeAuth(initializeApp(config.firebase), {
  persistence: inMemoryPersistence,
});
let verifier;
let confirmation;
let busy = false;

function showStep(name) {
  for (const step of ["phone", "code", "confirm"]) {
    $(step + "-step").hidden = step !== name;
  }
}
function report(message) {
  status.textContent = message;
}
function createVerifier() {
  verifier?.clear();
  $("recaptcha").replaceChildren();
  verifier = new RecaptchaVerifier(auth, "recaptcha", { size: "normal" });
  return verifier.render();
}
async function reset() {
  confirmation = undefined;
  $("phone").value = "";
  $("code").value = "";
  $("confirm").checked = false;
  $("masked-number").textContent = "";
  showStep("phone");
  send.disabled = true;
  await signOut(auth);
  await createVerifier();
  send.disabled = false;
  report("Enter your registered number in international format.");
}
function busyForm(form, operation) {
  return async (event) => {
    event.preventDefault();
    if (busy) return;
    busy = true;
    const buttons = [...form.querySelectorAll("button")];
    buttons.forEach((button) => button.disabled = true);
    try {
      await operation();
    } finally {
      busy = false;
      buttons.forEach((button) => button.disabled = false);
    }
  };
}
$("phone-form").addEventListener("submit", busyForm($("phone-form"), async () => {
  try {
    report("Requesting verification…");
    confirmation = await signInWithPhoneNumber(auth, $("phone").value.trim(), verifier);
    showStep("code");
    $("code").focus();
    report("Enter the code sent to your number.");
  } catch (_) {
    report("Could not request a code. Check the number or try again shortly.");
    try {
      await createVerifier();
    } catch (_) {
      report("Verification could not start. Reload the page to try again.");
    }
  }
}));
$("code-form").addEventListener("submit", busyForm($("code-form"), async () => {
  try {
    if (!confirmation) throw new Error("Missing verification session");
    const result = await confirmation.confirm($("code").value);
    $("code").value = "";
    const number = result.user.phoneNumber;
    if (!number) throw new Error("Missing verified phone number");
    $("masked-number").textContent = number.slice(-4);
    showStep("confirm");
    report("Number verified. Review and confirm your request.");
  } catch (_) {
    $("code").value = "";
    report("Verification failed. Check the code or start again.");
  }
}));
for (const id of ["restart-code", "cancel"]) {
  $(id).addEventListener("click", async () => {
    if (busy) return;
    busy = true;
    try {
      await reset();
    } catch (_) {
      report("Reload the page to restart verification.");
    } finally {
      busy = false;
    }
  });
}
$("delete-form").addEventListener("submit", busyForm($("delete-form"), async () => {
  if (!$("confirm").checked || !auth.currentUser) {
    report("Verify your number and confirm the request first.");
    return;
  }
  try {
    report("Submitting your deletion request…");
    const token = await auth.currentUser.getIdToken();
    const response = await fetch(endpoint, {
      method: "POST",
      credentials: "omit",
      cache: "no-store",
      headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
      body: "{}",
    });
    const result = await response.json();
    if (response.status !== 202 || result.status !== "accepted" ||
        typeof result.job_id !== "string") {
      if (response.status === 401) {
        await reset();
        report("Verification expired. Verify your number again.");
      } else {
        report("Deletion could not be confirmed. You can retry or contact support.");
      }
      return;
    }
    for (const id of ["phone", "code"]) $(id).value = "";
    $("masked-number").textContent = "";
    $("confirm").checked = false;
    showStep("");
    $("reference").textContent = result.job_id;
    $("receipt").hidden = false;
    report("Request accepted. Deletion is processing.");
    await signOut(auth).catch(() => {});
  } catch (_) {
    report("We could not confirm the request. Retry safely or contact support.");
  }
}));
reset().catch(() => {
  report("Phone verification is unavailable. Reload the page or contact support.");
});
