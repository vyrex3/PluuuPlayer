(function (global) {
    var U = global.PluuuUtil;
    var current = null;

    function focusables(root) {
        return U.$all("[data-focus]", root || document).filter(function (node) {
            return !node.disabled && node.offsetParent !== null && node.getAttribute("data-focus") !== "off";
        });
    }

    function rect(node) {
        return node.getBoundingClientRect();
    }

    function center(node) {
        var r = rect(node);
        return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    }

    function score(from, to, dir) {
        var a = center(from);
        var b = center(to);
        var dx = b.x - a.x;
        var dy = b.y - a.y;
        if (dir === "left" && dx >= -8) return Infinity;
        if (dir === "right" && dx <= 8) return Infinity;
        if (dir === "up" && dy >= -8) return Infinity;
        if (dir === "down" && dy <= 8) return Infinity;
        var primary = (dir === "left" || dir === "right") ? Math.abs(dx) : Math.abs(dy);
        var secondary = (dir === "left" || dir === "right") ? Math.abs(dy) : Math.abs(dx);
        return primary + secondary * 2.2;
    }

    function setFocus(node) {
        if (!node) return;
        if (current && current !== node) current.classList.remove("focused");
        current = node;
        node.classList.add("focused");
        try { node.focus({ preventScroll: true }); } catch (err) { node.focus(); }
        if (node.scrollIntoView) node.scrollIntoView({ block: "nearest", inline: "nearest" });
    }

    function focusFirst(root, preferred) {
        var scope = root || document;
        var list = focusables(scope);
        var start = preferred || scope.querySelector("[data-focus-start]");
        var pick = start && list.indexOf(start) !== -1 ? start : list[0];
        if (pick) setFocus(pick);
        return pick;
    }

    function move(dir) {
        var list = focusables();
        if (!list.length) return;
        if (!current || list.indexOf(current) === -1) {
            setFocus(list[0]);
            return;
        }
        var best = null;
        var bestScore = Infinity;
        list.forEach(function (node) {
            if (node === current) return;
            var value = score(current, node, dir);
            if (value < bestScore) {
                bestScore = value;
                best = node;
            }
        });
        if (best) setFocus(best);
    }

    function activate() {
        if (!current) return;
        if (current.tagName === "INPUT" || current.tagName === "TEXTAREA") {
            current.focus();
            return;
        }
        current.click();
    }

    function currentNode() {
        return current;
    }

    document.addEventListener("focusin", function (event) {
        if (event.target && event.target.getAttribute && event.target.getAttribute("data-focus") != null) {
            setFocus(event.target);
        }
    });

    global.PluuuNav = {
        focusables: focusables,
        setFocus: setFocus,
        focusFirst: focusFirst,
        move: move,
        activate: activate,
        current: currentNode
    };
})(window);
