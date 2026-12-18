(() => {
  const dialog = document.getElementById("setup");
  if (!dialog?.showModal) return;

  const tool = dialog.querySelector("select");
  const help = dialog.querySelector("#setup-help");
  const prompt = dialog.querySelector("#setup-prompt");
  const status = dialog.querySelector('[role="status"]');
  const instructions = {
    install: "Help me get set up with Snap-O from https://openai.github.io/snap-o/",
    network: "Add Snap-O Network to this Android app. Follow https://openai.github.io/snap-o/network-inspector.html and use the HTTP client we already have. Help me inspect the app’s network requests in Snap-O.",
    capture: "Help me open my Android screen in Snap-O’s Live Preview on this Mac. See https://openai.github.io/snap-o/",
    tweaks: "Set up Snap-O Tweaks in this Android app using https://openai.github.io/snap-o/tweaks.html. Help me add my first tweak and show me how to use it.",
  };

  function updatePrompt() {
    const needsProject = tool.value === "network" || tool.value === "tweaks";
    help.textContent = needsProject
      ? "Open your Android project in Codex and paste this prompt."
      : "Copy this prompt and paste it into Codex on your Mac.";
    prompt.textContent = instructions[tool.value];
    status.textContent = "";
  }

  for (const button of document.querySelectorAll("[data-setup]")) {
    button.hidden = false;
    button.addEventListener("click", () => {
      tool.value = button.dataset.setup;
      updatePrompt();
      dialog.showModal();
    });
  }
  tool.addEventListener("change", updatePrompt);
  dialog.querySelector(".copy-prompt").addEventListener("click", async () => {
    const text = prompt.textContent;
    try {
      await navigator.clipboard.writeText(text);
      if (text === prompt.textContent) status.textContent = "Copied";
    } catch {
      if (!dialog.open || text !== prompt.textContent) return;
      prompt.focus();
      window.getSelection().selectAllChildren(prompt);
      status.textContent = "Select Copy from the Edit menu.";
    }
  });
})();
