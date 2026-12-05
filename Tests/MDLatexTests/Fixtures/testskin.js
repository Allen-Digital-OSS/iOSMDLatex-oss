// Sample skin script for SkinTests: records that both hooks ran.
window.MDLatexSkin = {
    apply: function (body) { body.dataset.skinApplied = 'yes'; },
    afterRender: function (container) {
        container.dataset.afterRenders = String(Number(container.dataset.afterRenders || 0) + 1);
    }
};
