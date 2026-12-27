(() => {
  const toggle = document.querySelector(".nav-toggle");
  const nav = document.getElementById("site-nav");

  if (toggle && nav) {
    const closeNav = () => {
      toggle.setAttribute("aria-expanded", "false");
      toggle.textContent = "Menu";
      nav.classList.remove("is-open");
    };

    toggle.addEventListener("click", () => {
      const isOpen = toggle.getAttribute("aria-expanded") === "true";
      toggle.setAttribute("aria-expanded", String(!isOpen));
      toggle.textContent = isOpen ? "Menu" : "Close";
      nav.classList.toggle("is-open", !isOpen);
    });

    nav.querySelectorAll("a").forEach((link) => {
      link.addEventListener("click", closeNav);
    });

    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape" && toggle.getAttribute("aria-expanded") === "true") {
        closeNav();
        toggle.focus();
      }
    });

    document.addEventListener("click", (event) => {
      if (toggle.getAttribute("aria-expanded") !== "true") return;
      if (nav.contains(event.target) || toggle.contains(event.target)) return;
      closeNav();
    });
  }

  const status = document.querySelector("[data-release-status]");
  if (!status) return;

  const apiUrl = "https://api.github.com/repos/shido275/Obtainium-Nexus/releases?per_page=1";

  fetch(apiUrl, { headers: { Accept: "application/vnd.github+json" } })
    .then((response) => {
      if (!response.ok) throw new Error(`GitHub returned ${response.status}`);
      return response.json();
    })
    .then((releases) => {
      if (!Array.isArray(releases) || releases.length === 0) {
        status.textContent = "No releases are published yet. Watch the repository for the first build.";
        return;
      }

      const release = releases[0];
      const label = document.createElement("span");
      label.className = "status-label";
      label.textContent = "Latest release";

      const link = document.createElement("a");
      link.href = release.html_url || "https://github.com/shido275/Obtainium-Nexus/releases";
      link.textContent = release.tag_name || release.name || "Release";

      const parts = [label, link];

      if (release.published_at) {
        const date = new Date(release.published_at);
        if (!Number.isNaN(date.getTime())) {
          const formatted = date.toLocaleDateString("en", {
            month: "short",
            day: "numeric",
            year: "numeric",
          });
          const dateNode = document.createTextNode(` · ${formatted}`);
          parts.push(dateNode);
        }
      }

      const assetCount = Array.isArray(release.assets) ? release.assets.length : 0;
      if (assetCount > 0) {
        parts.push(
          document.createTextNode(` · ${assetCount} file${assetCount === 1 ? "" : "s"}`),
        );
      }

      status.replaceChildren(...parts);
    })
    .catch(() => {
      status.textContent = "See GitHub Releases for current builds and source.";
    });
})();
