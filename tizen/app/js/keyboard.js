(function (global) {
    var U = global.PluuuUtil;
    var Nav = global.PluuuNav;
    var overlay = null;
    var value = "";
    var onDone = null;
    var password = false;

    var ROWS = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
        ["q", "w", "e", "r", "t", "z", "u", "i", "o", "p"],
        ["a", "s", "d", "f", "g", "h", "j", "k", "l", "-"],
        ["y", "x", "c", "v", "b", "n", "m", ".", "/", ":" ],
        ["Leer", "Löschen", "Groß", "Fertig", "Abbrechen"]
    ];
    var shift = false;

    function close() {
        if (overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay);
        overlay = null;
        onDone = null;
    }

    function shown() {
        if (!password) return value;
        return value.replace(/./g, "•");
    }

    function render() {
        var display = overlay.querySelector(".kb-value");
        display.textContent = shown() || " ";
        U.$all(".kb-key", overlay).forEach(function (key) {
            var label = key.getAttribute("data-key");
            if (label.length === 1) key.textContent = shift ? label.toUpperCase() : label;
        });
    }

    function typeKey(key) {
        if (key === "Leer") value += " ";
        else if (key === "Löschen") value = value.slice(0, -1);
        else if (key === "Groß") shift = !shift;
        else if (key === "Fertig") {
            var done = onDone;
            var result = value;
            close();
            if (done) done(result);
            return;
        } else if (key === "Abbrechen") {
            close();
            Nav.focusFirst();
            return;
        } else {
            value += shift ? key.toUpperCase() : key;
            shift = false;
        }
        render();
    }

    function open(options) {
        close();
        value = options.value || "";
        password = !!options.password;
        onDone = options.onDone;
        shift = false;
        overlay = U.el("div", { className: "keyboard-overlay", id: "keyboard" });
        overlay.appendChild(U.el("div", { className: "kb-title", text: options.title || "Eingabe" }));
        overlay.appendChild(U.el("div", { className: "kb-value" }));
        ROWS.forEach(function (row) {
            var line = U.el("div", { className: "kb-row" });
            row.forEach(function (key) {
                var btn = U.el("button", {
                    className: "kb-key" + (key.length > 1 ? " wide" : ""),
                    "data-focus": "1",
                    "data-key": key,
                    text: key
                });
                btn.addEventListener("click", function () { typeKey(key); });
                line.appendChild(btn);
            });
            overlay.appendChild(line);
        });
        document.body.appendChild(overlay);
        render();
        Nav.focusFirst(overlay);
    }

    function isOpen() {
        return !!overlay;
    }

    function handleBack() {
        if (!overlay) return false;
        close();
        Nav.focusFirst();
        return true;
    }

    global.PluuuKeyboard = {
        open: open,
        close: close,
        isOpen: isOpen,
        handleBack: handleBack
    };
})(window);
