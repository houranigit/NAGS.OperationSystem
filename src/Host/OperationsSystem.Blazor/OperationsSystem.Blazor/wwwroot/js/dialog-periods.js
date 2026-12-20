// Run clipboard access inside the user's gesture, including when Blazor is running on the server.
(() => {
    const localDates = new WeakMap();
    const owner = field => field.closest(".rz-dialog") ?? document;
    const fieldFor = target => target.closest?.("button.time-key, [data-date-copy], [data-date-paste]")
        ?.closest("[data-calendar-date]");

    function copied(field, date) {
        const entry = { date, localOnly: false };
        localDates.set(owner(field), entry);
        const button = field.querySelector("[data-date-copy]");
        const status = field.querySelector(".date-status");
        button.dataset.copied = "";
        status.textContent = button.dataset.copiedLabel;
        setTimeout(() => {
            delete button.dataset.copied;
            status.textContent = "";
        }, 1400);
        return entry;
    }

    function paste(input, text) {
        // Only an editable date has this input. Never send unrelated clipboard contents to the server.
        if (!input.isConnected) return;
        const value = text?.trim() ?? "";
        input.value = /^(?:\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2})?|\d{1,2} [a-z]{3} \d{4})$/i.test(value) ? value : "";
        input.dispatchEvent(new Event("input", { bubbles: true }));
        input.value = "";
    }

    document.addEventListener("copy", event => {
        const field = fieldFor(event.target);
        const date = field?.dataset.calendarDate;
        if (!date || !event.clipboardData || !window.getSelection()?.isCollapsed) return;
        event.clipboardData.setData("text/plain", date);
        event.preventDefault();
        copied(field, date);
    });

    document.addEventListener("paste", event => {
        const input = fieldFor(event.target)?.querySelector("[data-date-input]");
        if (!input || !event.clipboardData) return;
        event.preventDefault();
        paste(input, event.clipboardData.getData("text/plain"));
    });

    document.addEventListener("click", async event => {
        const button = event.target.closest?.("[data-date-copy], [data-date-paste]");
        const field = button?.closest("[data-calendar-date]");
        if (!field) return;

        if (button.hasAttribute("data-date-copy")) {
            const date = field.dataset.calendarDate;
            if (!date) return;
            const entry = copied(field, date);
            try {
                await navigator.clipboard.writeText(date);
            } catch {
                // A blocked write leaves an older value on the system clipboard.
                entry.localOnly = true;
            }
            return;
        }

        const input = field.querySelector("[data-date-input]");
        if (!input) return;
        const local = localDates.get(owner(field));
        let text = local?.date;
        if (!local?.localOnly) {
            try {
                text = await navigator.clipboard.readText();
            } catch {
                // A browser may allow copying but deny clipboard reads. Use only this dialog's copy.
            }
        }
        paste(input, text);
    });
})();
