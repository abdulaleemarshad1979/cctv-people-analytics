const urlParams = new URLSearchParams(window.location.search);
const redirectParam = urlParams.get("redirect") || "/";
const alertEl = document.getElementById("errorAlert");
const msgEl = document.getElementById("errorMessage");
if (urlParams.get("error") === "expired") { msgEl.textContent = "Session expired. Please log in again."; alertEl.style.display = "flex"; }

function togglePasswordVisibility() {
  const pwd = document.getElementById("password");
  const toggleText = document.getElementById("passwordToggleText");
  pwd.type = pwd.type === "password" ? "text" : "password";
  toggleText.textContent = pwd.type === "password" ? "Show" : "Hide";
}

document.getElementById("loginForm").addEventListener("submit", async (e) => {
  e.preventDefault();
  const form = e.target, btn = document.getElementById("submitBtn");
  alertEl.style.display = "none"; btn.disabled = true;
  try {
    const res = await fetch("/login", {
      method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ username: form.username.value.trim(), password: form.password.value, redirect: redirectParam })
    });
    const data = await res.json().catch(() => ({}));
    if (res.ok) { window.location.href = data.redirect || "/"; return; }
    msgEl.textContent = data.detail || (res.status === 429 ? "Too many attempts. Wait a minute and try again." : "Invalid username or password.");
  } catch (err) {
    msgEl.textContent = "Connection error. Please try again.";
  }
  alertEl.style.display = "flex"; btn.disabled = false;
});

document.getElementById("togglePasswordBtn").addEventListener("click", togglePasswordVisibility);
