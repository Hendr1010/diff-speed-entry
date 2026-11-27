// diff-speed-01-run-20261126 entry: a faster drop-in for makefun-diff 1.0.0.
// Own code. Two engines, same exact answer:
//  - WebAssembly: an anchor-segmented Myers diff compiled from diff2.wat (shipped
//    in this repo). It works on the JSON-escaped bytes of the two texts, which is
//    safe because JSON escaping is injective and line equality is byte equality
//    of the escaped form. Returns null (-1) for a case it cannot handle, and the
//    JavaScript engine below answers that case instead.
//  - JavaScript fallback: the same anchor-segmented Myers with a repair pass,
//    written directly in this file. It is the proven-exact ground truth the WASM
//    was validated against (44/44 byte-exact on regenerated oracle sets).
// run(input) takes { old, new } strings (the stock driver contract).
// runRaw(buf) takes the raw /input/cases.json buffer and answers every case
// without a JSON.parse round-trip (zero-copy direct-JSON); it returns null when
// the buffer does not match the expected layout, and the driver then falls back
// to JSON.parse + run() per case. Nothing is cached from one case to the next:
// each case is diffed from its own input alone.

const WASM_B64 = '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AAAhBCAAIAQ6AAAgAEEBaiEADAALCyAACxEAIAAgASAC/AoAACAAIAJqC9UBACABQYABSQRAIAAgAToAACAAQQFqDwsgAUGAEEkEQCAAQcABIAFBBnZyOgAAIABBAWpBgAEgAUE/cXI6AAAgAEECag8LIAFBgIAESQRAIABB4AEgAUEMdnI6AAAgAEEBakGAASABQQZ2QT9xcjoAACAAQQJqQYABIAFBP3FyOgAAIABBA2oPCyAAQfABIAFBEnZyOgAAIABBAWpBgAEgAUEMdkE/cXI6AAAgAEECakGAASABQQZ2QT9xcjoAACAAQQNqQYABIAFBP3FyOgAAIABBBGoLiQEBA38gACABQQFqahAEIQIgAiEEIAJBAE4EQCACQYCwA08gAkH/twNNcQRAIAAgAUEGamotAABB3ABGIAAgAUEHamotAABB9QBGcQRAIAAgAUEHamoQBCEDIANBgLgDTyADQf+/A01xBEBBgIAEIAJBgLADa0EKdCADQYC4A2tqaiEECwsLCyAEC+MDAQV/IAAgAToAACAAQQFqIQBBACEEQQAhBQJAA0AgBCADTw0BIAIgBGotAAAhBiAGQdwARgRAIAIgBEEBamotAAAhByAHQe4ARgRAIABBCjoAACAAQQFqIQBBASEFIARBAmohBAsgB0HyAEYEQCAAQQ06AAAgAEEBaiEAIARBAmohBAsgB0HcAEYEQCAAQdwAOgAAIABBAWohACAEQQJqIQQLIAdBIkYEQCAAQSI6AAAgAEEBaiEAIARBAmohBAsgB0EvRgRAIABBLzoAACAAQQFqIQAgBEECaiEECyAHQeIARgRAIABBCDoAACAAQQFqIQAgBEECaiEECyAHQeYARgRAIABBDDoAACAAQQFqIQAgBEECaiEECyAHQfQARgRAIABBCToAACAAQQFqIQAgBEECaiEECyAHQfUARgRAIAIgBBALIQggCEEASARAIABB3AA6AAAgAEEBaiEAIARBAWohBAUgCEGAgARPBEAgBEEMaiEEBSAEQQZqIQQLIAhBCkYEQEEBIQULIAAgCBAKIQALCwwBBSAAIAY6AAAgAEEBaiEAIARBAWohBAwBCwsLIAVFBEAgAEEKOgAAIABBAWohACAAQSU6AAAgAEEBaiEAIABBCjoAACAAQQFqIQALIAALxQoBH38gBCEFQQAhBkEAIQdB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IEEEbGooAgAhIyMUICBBBGxqKAIAISQLICMgIUEBamshJSAkICJBAWprISYgJUUEQCAmIScFICZFBEAgJSEnBSMFIAggIWpBAWpBBGxqICUjBiAIICJqQQFqQQRsaiAmIx0QBiEoIChBAEgEQEF/IScFQQAhKUEAISoCQANAICogKE8NASMdICpBCGxqKAIAQQBHBEAgKSMdICpBCGxBBGpqKAIAaiEpCyAqQQFqISoMAAsLICkhJwsLCyMcICBBBGxqICc2AgAgIEEBaiEgDAALC0EAISwCQANAICxBCE8NAUEAIStBACEgAkADQCAgIA1LDQEgKw0BIxwgIEEEbGooAgBBBk4EQCArRQRAICAhLSAgQQFqIS4gLUEATiAuIA1NcQRAIC1FBEBBfyEhQX8hIgUjEyAtQQFrQQRsaigCACEhIxQgLUEBa0EEbGooAgAhIgsgLiANRgRAIAohIyALISQFIxMgLkEEbGooAgAhIyMUIC5BBGxqKAIAISQLICMgIUEBamshJSAkICJBAWprISYgJSAmakGACE0EQEEAIS8gLSEqQQAhMAJAA0AgKiAuSw0BIxwgKkEEbGooAgBBf0YEQEEBITALIC8jHCAqQQRsaigCAGohLyAqQQFqISoMAAsLICUgJk4EQCAlICZrITEFICYgJWshMQsgMEUgLyAxSnEEQCAjICFBAWprISUgJCAiQQFqayEmICVFBEAgJiEnBSAmRQRAICUhJwUjBSAIICFqQQFqQQRsaiAlIwYgCCAiakEBakEEbGogJiMdEAYhKCAoQQBIBEBBfyEnBUEAISlBACEqAkADQCAqIChPDQEjHSAqQQhsaigCAEEARwRAICkjHSAqQQhsQQRqaigCAGohKQsgKkEBaiEqDAALCyApIScLCwsgJ0EATiAnIC9IcQRAIC0hKgJAA0AgKiANIC4gLWtrTw0BIxMgKkEEbGojEyAqIC4gLWtqQQRsaigCADYCACMUICpBBGxqIxQgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyMcIC1BBGxqICc2AgAgLUEBaiEqAkADQCAqIA0gLiAta2tLDQEjHCAqQQRsaiMcICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsgDSAuIC1rayENQQEhKwsLCwsLICtFBEAgICEtICBBAmohLiAtQQBOIC4gDU1xBEAgLUUEQEF/ISFBfyEiBSMTIC1BAWtBBGxqKAIAISEjFCAtQQFrQQRsaigCACEiCyAuIA1GBEAgCiEjIAshJAUjEyAuQQRsaigCACEjIxQgLkEEbGooAgAhJAsgIyAhQQFqayElICQgIkEBamshJiAlICZqQYAITQRAQQAhLyAtISpBACEwAkADQCAqIC5LDQEjHCAqQQRsaigCAEF/RgRAQQEhMAsgLyMcICpBBGxqKAIAaiEvICpBAWohKgwACwsgJSAmTgRAICUgJmshMQUgJiAlayExCyAwRSAvIDFKcQRAICMgIUEBamshJSAkICJBAWprISYgJUUEQCAmIScFICZFBEAgJSEnBSMFIAggIWpBAWpBBGxqICUjBiAIICJqQQFqQQRsaiAmIx0QBiEoIChBAEgEQEF/IScFQQAhKUEAISoCQANAICogKE8NASMdICpBCGxqKAIAQQBHBEAgKSMdICpBCGxBBGpqKAIAaiEpCyAqQQFqISoMAAsLICkhJwsLCyAnQQBOICcgL0hxBEAgLSEqAkADQCAqIA0gLiAta2tPDQEjEyAqQQRsaiMTICogLiAta2pBBGxqKAIANgIAIxQgKkEEbGojFCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIxwgLUEEbGogJzYCACAtQQFqISoCQANAICogDSAuIC1ra0sNASMcICpBBGxqIxwgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyANIC4gLWtrIQ1BASErCwsLCwsgK0UEQCAgIS0gIEEEaiEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICAhLSAgQQhqIS4gLUEATiAuIA1NcQRAIC1FBEBBfyEhQX8hIgUjEyAtQQFrQQRsaigCACEhIxQgLUEBa0EEbGooAgAhIgsgLiANRgRAIAohIyALISQFIxMgLkEEbGooAgAhIyMUIC5BBGxqKAIAISQLICMgIUEBamshJSAkICJBAWprISYgJSAmakGACE0EQEEAIS8gLSEqQQAhMAJAA0AgKiAuSw0BIxwgKkEEbGooAgBBf0YEQEEBITALIC8jHCAqQQRsaigCAGohLyAqQQFqISoMAAsLICUgJk4EQCAlICZrITEFICYgJWshMQsgMEUgLyAxSnEEQCAjICFBAWprISUgJCAiQQFqayEmICVFBEAgJiEnBSAmRQRAICUhJwUjBSAIICFqQQFqQQRsaiAlIwYgCCAiakEBakEEbGogJiMdEAYhKCAoQQBIBEBBfyEnBUEAISlBACEqAkADQCAqIChPDQEjHSAqQQhsaigCAEEARwRAICkjHSAqQQhsQQRqaigCAGohKQsgKkEBaiEqDAALCyApIScLCwsgJ0EATiAnIC9IcQRAIC0hKgJAA0AgKiANIC4gLWtrTw0BIxMgKkEEbGojEyAqIC4gLWtqQQRsaigCADYCACMUICpBBGxqIxQgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyMcIC1BBGxqICc2AgAgLUEBaiEqAkADQCAqIA0gLiAta2tLDQEjHCAqQQRsaiMcICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsgDSAuIC1rayENQQEhKwsLCwsLICtFBEAgICEtICBBEGohLiAtQQBOIC4gDU1xBEAgLUUEQEF/ISFBfyEiBSMTIC1BAWtBBGxqKAIAISEjFCAtQQFrQQRsaigCACEiCyAuIA1GBEAgCiEjIAshJAUjEyAuQQRsaigCACEjIxQgLkEEbGooAgAhJAsgIyAhQQFqayElICQgIkEBamshJiAlICZqQYAITQRAQQAhLyAtISpBACEwAkADQCAqIC5LDQEjHCAqQQRsaigCAEF/RgRAQQEhMAsgLyMcICpBBGxqKAIAaiEvICpBAWohKgwACwsgJSAmTgRAICUgJmshMQUgJiAlayExCyAwRSAvIDFKcQRAICMgIUEBamshJSAkICJBAWprISYgJUUEQCAmIScFICZFBEAgJSEnBSMFIAggIWpBAWpBBGxqICUjBiAIICJqQQFqQQRsaiAmIx0QBiEoIChBAEgEQEF/IScFQQAhKUEAISoCQANAICogKE8NASMdICpBCGxqKAIAQQBHBEAgKSMdICpBCGxBBGpqKAIAaiEpCyAqQQFqISoMAAsLICkhJwsLCyAnQQBOICcgL0hxBEAgLSEqAkADQCAqIA0gLiAta2tPDQEjEyAqQQRsaiMTICogLiAta2pBBGxqKAIANgIAIxQgKkEEbGojFCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIxwgLUEEbGogJzYCACAtQQFqISoCQANAICogDSAuIC1ra0sNASMcICpBBGxqIxwgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyANIC4gLWtrIQ1BASErCwsLCwsgK0UEQCAgIS0gIEEgaiEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICAhLSAgQcAAaiEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICAhLSAgQYABaiEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICAhLSAgQYACaiEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICBBAWshLSAgIS4gLUEATiAuIA1NcQRAIC1FBEBBfyEhQX8hIgUjEyAtQQFrQQRsaigCACEhIxQgLUEBa0EEbGooAgAhIgsgLiANRgRAIAohIyALISQFIxMgLkEEbGooAgAhIyMUIC5BBGxqKAIAISQLICMgIUEBamshJSAkICJBAWprISYgJSAmakGACE0EQEEAIS8gLSEqQQAhMAJAA0AgKiAuSw0BIxwgKkEEbGooAgBBf0YEQEEBITALIC8jHCAqQQRsaigCAGohLyAqQQFqISoMAAsLICUgJk4EQCAlICZrITEFICYgJWshMQsgMEUgLyAxSnEEQCAjICFBAWprISUgJCAiQQFqayEmICVFBEAgJiEnBSAmRQRAICUhJwUjBSAIICFqQQFqQQRsaiAlIwYgCCAiakEBakEEbGogJiMdEAYhKCAoQQBIBEBBfyEnBUEAISlBACEqAkADQCAqIChPDQEjHSAqQQhsaigCAEEARwRAICkjHSAqQQhsQQRqaigCAGohKQsgKkEBaiEqDAALCyApIScLCwsgJ0EATiAnIC9IcQRAIC0hKgJAA0AgKiANIC4gLWtrTw0BIxMgKkEEbGojEyAqIC4gLWtqQQRsaigCADYCACMUICpBBGxqIxQgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyMcIC1BBGxqICc2AgAgLUEBaiEqAkADQCAqIA0gLiAta2tLDQEjHCAqQQRsaiMcICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsgDSAuIC1rayENQQEhKwsLCwsLICtFBEAgIEECayEtICAhLiAtQQBOIC4gDU1xBEAgLUUEQEF/ISFBfyEiBSMTIC1BAWtBBGxqKAIAISEjFCAtQQFrQQRsaigCACEiCyAuIA1GBEAgCiEjIAshJAUjEyAuQQRsaigCACEjIxQgLkEEbGooAgAhJAsgIyAhQQFqayElICQgIkEBamshJiAlICZqQYAITQRAQQAhLyAtISpBACEwAkADQCAqIC5LDQEjHCAqQQRsaigCAEF/RgRAQQEhMAsgLyMcICpBBGxqKAIAaiEvICpBAWohKgwACwsgJSAmTgRAICUgJmshMQUgJiAlayExCyAwRSAvIDFKcQRAICMgIUEBamshJSAkICJBAWprISYgJUUEQCAmIScFICZFBEAgJSEnBSMFIAggIWpBAWpBBGxqICUjBiAIICJqQQFqQQRsaiAmIx0QBiEoIChBAEgEQEF/IScFQQAhKUEAISoCQANAICogKE8NASMdICpBCGxqKAIAQQBHBEAgKSMdICpBCGxBBGpqKAIAaiEpCyAqQQFqISoMAAsLICkhJwsLCyAnQQBOICcgL0hxBEAgLSEqAkADQCAqIA0gLiAta2tPDQEjEyAqQQRsaiMTICogLiAta2pBBGxqKAIANgIAIxQgKkEEbGojFCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIxwgLUEEbGogJzYCACAtQQFqISoCQANAICogDSAuIC1ra0sNASMcICpBBGxqIxwgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyANIC4gLWtrIQ1BASErCwsLCwsgK0UEQCAgQQRrIS0gICEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICBBCGshLSAgIS4gLUEATiAuIA1NcQRAIC1FBEBBfyEhQX8hIgUjEyAtQQFrQQRsaigCACEhIxQgLUEBa0EEbGooAgAhIgsgLiANRgRAIAohIyALISQFIxMgLkEEbGooAgAhIyMUIC5BBGxqKAIAISQLICMgIUEBamshJSAkICJBAWprISYgJSAmakGACE0EQEEAIS8gLSEqQQAhMAJAA0AgKiAuSw0BIxwgKkEEbGooAgBBf0YEQEEBITALIC8jHCAqQQRsaigCAGohLyAqQQFqISoMAAsLICUgJk4EQCAlICZrITEFICYgJWshMQsgMEUgLyAxSnEEQCAjICFBAWprISUgJCAiQQFqayEmICVFBEAgJiEnBSAmRQRAICUhJwUjBSAIICFqQQFqQQRsaiAlIwYgCCAiakEBakEEbGogJiMdEAYhKCAoQQBIBEBBfyEnBUEAISlBACEqAkADQCAqIChPDQEjHSAqQQhsaigCAEEARwRAICkjHSAqQQhsQQRqaigCAGohKQsgKkEBaiEqDAALCyApIScLCwsgJ0EATiAnIC9IcQRAIC0hKgJAA0AgKiANIC4gLWtrTw0BIxMgKkEEbGojEyAqIC4gLWtqQQRsaigCADYCACMUICpBBGxqIxQgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyMcIC1BBGxqICc2AgAgLUEBaiEqAkADQCAqIA0gLiAta2tLDQEjHCAqQQRsaiMcICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsgDSAuIC1rayENQQEhKwsLCwsLICtFBEAgIEEQayEtICAhLiAtQQBOIC4gDU1xBEAgLUUEQEF/ISFBfyEiBSMTIC1BAWtBBGxqKAIAISEjFCAtQQFrQQRsaigCACEiCyAuIA1GBEAgCiEjIAshJAUjEyAuQQRsaigCACEjIxQgLkEEbGooAgAhJAsgIyAhQQFqayElICQgIkEBamshJiAlICZqQYAITQRAQQAhLyAtISpBACEwAkADQCAqIC5LDQEjHCAqQQRsaigCAEF/RgRAQQEhMAsgLyMcICpBBGxqKAIAaiEvICpBAWohKgwACwsgJSAmTgRAICUgJmshMQUgJiAlayExCyAwRSAvIDFKcQRAICMgIUEBamshJSAkICJBAWprISYgJUUEQCAmIScFICZFBEAgJSEnBSMFIAggIWpBAWpBBGxqICUjBiAIICJqQQFqQQRsaiAmIx0QBiEoIChBAEgEQEF/IScFQQAhKUEAISoCQANAICogKE8NASMdICpBCGxqKAIAQQBHBEAgKSMdICpBCGxBBGpqKAIAaiEpCyAqQQFqISoMAAsLICkhJwsLCyAnQQBOICcgL0hxBEAgLSEqAkADQCAqIA0gLiAta2tPDQEjEyAqQQRsaiMTICogLiAta2pBBGxqKAIANgIAIxQgKkEEbGojFCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIxwgLUEEbGogJzYCACAtQQFqISoCQANAICogDSAuIC1ra0sNASMcICpBBGxqIxwgKiAuIC1rakEEbGooAgA2AgAgKkEBaiEqDAALCyANIC4gLWtrIQ1BASErCwsLCwsgK0UEQCAgQSBrIS0gICEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICBBwABrIS0gICEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICBBgAFrIS0gICEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCyArRQRAICBBgAJrIS0gICEuIC1BAE4gLiANTXEEQCAtRQRAQX8hIUF/ISIFIxMgLUEBa0EEbGooAgAhISMUIC1BAWtBBGxqKAIAISILIC4gDUYEQCAKISMgCyEkBSMTIC5BBGxqKAIAISMjFCAuQQRsaigCACEkCyAjICFBAWprISUgJCAiQQFqayEmICUgJmpBgAhNBEBBACEvIC0hKkEAITACQANAICogLksNASMcICpBBGxqKAIAQX9GBEBBASEwCyAvIxwgKkEEbGooAgBqIS8gKkEBaiEqDAALCyAlICZOBEAgJSAmayExBSAmICVrITELIDBFIC8gMUpxBEAgIyAhQQFqayElICQgIkEBamshJiAlRQRAICYhJwUgJkUEQCAlIScFIwUgCCAhakEBakEEbGogJSMGIAggImpBAWpBBGxqICYjHRAGISggKEEASARAQX8hJwVBACEpQQAhKgJAA0AgKiAoTw0BIx0gKkEIbGooAgBBAEcEQCApIx0gKkEIbEEEamooAgBqISkLICpBAWohKgwACwsgKSEnCwsLICdBAE4gJyAvSHEEQCAtISoCQANAICogDSAuIC1ra08NASMTICpBBGxqIxMgKiAuIC1rakEEbGooAgA2AgAjFCAqQQRsaiMUICogLiAta2pBBGxqKAIANgIAICpBAWohKgwACwsjHCAtQQRsaiAnNgIAIC1BAWohKgJAA0AgKiANIC4gLWtrSw0BIxwgKkEEbGojHCAqIC4gLWtqQQRsaigCADYCACAqQQFqISoMAAsLIA0gLiAta2shDUEBISsLCwsLCwsgIEEBaiEgDAALCyArRQ0BICxBAWohLAwACwtBACEYIAhBAEsEQCMVQQBBCGxqQQA2AgAjFUEAQQhsQQRqaiAINgIAQQEhGAtBfyERQX8hEkEAIQ4CQANAIA4gDUsNASAOIA1JBEAjEyAOQQRsaigCACETIxQgDkEEbGooAgAhFAUgCiETIAshFAsgEyARa0EBayEVIBQgEmtBAWshFiAVQQBHIBZBAEdyBEAgFUUEQCAYQQBLIxUgGEEBa0EIbGooAgBBAkZxBEAjFSAYQQFrQQhsQQRqaiMVIBhBAWtBCGxBBGpqKAIAIBZqNgIABSMVIBhBCGxqQQI2AgAjFSAYQQhsQQRqaiAWNgIAIBhBAWohGAsFIBZFBEAgGEEASyMVIBhBAWtBCGxqKAIAQQFGcQRAIxUgGEEBa0EIbEEEamojFSAYQQFrQQhsQQRqaigCACAVajYCAAUjFSAYQQhsakEBNgIAIxUgGEEIbEEEamogFTYCACAYQQFqIRgLBSMFIAggEWpBAWpBBGxqIBUjBiAIIBJqQQFqQQRsaiAWIxUgGEEIbGoQBiEXIBdBAEgEQEF/DwsgF0EASiAYQQBLIxUgGEEBa0EIbGooAgAjFSAYQQhsaigCAEZxcQRAIxUgGEEBa0EIbEEEamojFSAYQQFrQQhsQQRqaigCACMVIBhBCGxBBGpqKAIAajYCAEEBIRkCQANAIBkgF08NASMVIBggGUEBa2pBCGxqIxUgGCAZakEIbGooAgA2AgAjFSAYIBlBAWtqQQhsQQRqaiMVIBggGWpBCGxBBGpqKAIANgIAIBlBAWohGQwACwsgGCAXQQFraiEYBSAYIBdqIRgLCwsLIA4gDUkEQCAYQQBLIxUgGEEBa0EIbGooAgBBAEZxBEAjFSAYQQFrQQhsQQRqaiMVIBhBAWtBCGxBBGpqKAIAQQFqNgIABSMVIBhBCGxqQQA2AgAjFSAYQQhsQQRqakEBNgIAIBhBAWohGAsLIBMhESAUIRIgDkEBaiEODAALCyAJQQBLBEAgGEEASyMVIBhBAWtBCGxqKAIAQQBGcQRAIxUgGEEBa0EIbEEEamojFSAYQQFrQQhsQQRqaigCACAJajYCAAUjFSAYQQhsakEANgIAIxUgGEEIbEEEamogCTYCACAYQQFqIRgLCyMVIBggBCAFIwAQDQ8LC2MGAEGA4esXCw9tYWtlZnVuLWRpZmYvMSAAQZDh6xcLBG9sZD0AQZTh6xcLBSBuZXc9AEGZ4esXCwcgaHVua3M9AEGg4esXCwkgZGVsZXRlZD0AQanh6xcLCiBpbnNlcnRlZD0=';

const OUT_OFF = 16777216; // WASM patch output buffer offset (see diff2.wat header)
let wasm = null;
let wasmMem = null;
try {
  const bytes = Buffer.from(WASM_B64, 'base64');
  const mod = new WebAssembly.Module(bytes);
  wasm = new WebAssembly.Instance(mod, {}).exports;
  wasmMem = new Uint8Array(wasm.memory.buffer);
} catch {
  wasm = null;
  wasmMem = null;
}

function wasmCase(os, ol, ns, nl) {
  const len = wasm.diff_case(os, ol, ns, nl);
  if (len < 0) return null;
  return Buffer.from(wasmMem.subarray(OUT_OFF, OUT_OFF + len)).toString('utf8');
}

// Index of the closing unescaped quote of the JSON string value starting at
// `start` (right after its opening quote), or -1. A quote preceded by an odd
// number of backslashes is escaped (\" ), an even number is the closing quote.
function scanValueEnd(buf, start) {
  let p = start;
  while (true) {
    const q = buf.indexOf(0x22, p);
    if (q === -1) return -1;
    let bs = 0, k = q - 1;
    while (k >= start && buf[k] === 0x5c) { bs++; k--; }
    if (bs % 2 === 0) return q;
    p = q + 1;
  }
}

function findRanges(buf) {
  const ranges = [];
  let pos = 0;
  while (true) {
    const oIdx = buf.indexOf('"old":"', pos);
    if (oIdx === -1) break;
    // the old value must belong to an "input" object: `"input":{"old":"`
    if (oIdx < 9 || buf.subarray(oIdx - 9, oIdx).toString('latin1') !== '"input":{') return null;
    const oEnd = scanValueEnd(buf, oIdx + 7);
    if (oEnd === -1) return null;
    const nIdx = buf.indexOf('"new":"', oEnd);
    if (nIdx === -1) return null;
    const nEnd = scanValueEnd(buf, nIdx + 7);
    if (nEnd === -1) return null;
    if (buf[nEnd + 1] !== 0x7d) return null; // the new value must close the input object
    ranges.push([oIdx + 7, oEnd, nIdx + 7, nEnd]);
    pos = nEnd + 1;
  }
  return ranges;
}

export function runRaw(buf) {
  if (!wasm) return null;
  if (!Buffer.isBuffer(buf)) buf = Buffer.from(buf);
  if (buf.length < 2 || buf[0] !== 0x5b || buf[1] !== 0x7b) return null; // must start with '[{'
  if (buf.length >= OUT_OFF) return null; // must fit below the WASM output buffer
  const ranges = findRanges(buf);
  if (!ranges || ranges.length === 0) return null;
  // the case count must match the number of "id":" keys (one per case object;
  // a literal quote cannot appear inside a JSON string value, so this count is exact)
  let idCount = 0, ip = 0;
  while (true) {
    const ix = buf.indexOf('"id":"', ip);
    if (ix === -1) break;
    idCount++;
    ip = ix + 1;
  }
  if (idCount !== ranges.length) return null;
  // tail after the last case must be only whitespace + '}}]' (close input, close case, close array)
  const last = ranges[ranges.length - 1];
  let t = last[3] + 1;
  while (t < buf.length && (buf[t] === 0x20 || buf[t] === 0x0a || buf[t] === 0x0d || buf[t] === 0x09)) t++;
  if (t + 3 !== buf.length || buf[t] !== 0x7d || buf[t + 1] !== 0x7d || buf[t + 2] !== 0x5d) return null;
  wasmMem.set(buf, 0);
  const answers = [];
  for (const [os, oe, ns, ne] of ranges) {
    const out = wasmCase(os, oe - os, ns, ne - ns);
    if (out === null) return null;
    answers.push(out);
  }
  return answers;
}

export function run(input) {
  const oldText = input.old;
  const newText = input.new;
  if (wasm) {
    try {
      const oldEsc = Buffer.from(JSON.stringify(oldText).slice(1, -1), 'utf8');
      const newEsc = Buffer.from(JSON.stringify(newText).slice(1, -1), 'utf8');
      if (oldEsc.length + newEsc.length + 16 < OUT_OFF) {
        wasmMem.set(oldEsc, 0);
        const nOff = (oldEsc.length + 15) & ~15;
        wasmMem.set(newEsc, nOff);
        const out = wasmCase(0, oldEsc.length, nOff, newEsc.length);
        if (out !== null) return out;
      }
    } catch {
      // fall through to the JavaScript engine
    }
  }
  return runJS(oldText, newText);
}

// ---- JavaScript engine (fallback; also the proven-exact ground truth) ----

function lineStarts(text) {
  if (text.length === 0) return new Int32Array(0);
  const out = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === '\n') out.push(i + 1);
  if (text.endsWith('\n')) out.pop();
  return Int32Array.from(out);
}

function tokenizeAll(text, map) {
  const ids = new Int32Array(text.length + 1);
  const n = tokenize(text, map, ids, 0);
  return ids.subarray(0, n);
}

function runJS(oldText, newText) {
  const map = new Map();
  const a = tokenizeAll(oldText, map);
  const b = tokenizeAll(newText, map);
  const n = a.length, m = b.length;
  let pre = 0;
  while (pre < n && pre < m && a[pre] === b[pre]) pre++;
  let suf = 0;
  while (suf < n - pre && suf < m - pre && a[n - 1 - suf] === b[m - 1 - suf]) suf++;
  const n2 = n - pre - suf, m2 = m - pre - suf;
  const seg = segmentedRuns(a.subarray(pre, pre + n2), n2, b.subarray(pre, pre + m2), m2, map.size);
  const all = [[0, pre], ...seg.runs.map((r) => [r.kind, r.count]), [0, suf]];
  const mg = [];
  for (const [k, cnt] of all) {
    if (cnt === 0) continue;
    if (mg.length && mg[mg.length - 1][0] === k) mg[mg.length - 1][1] += cnt;
    else mg.push([k, cnt]);
  }
  return formatPatch(oldText, lineStarts(oldText), n, newText, lineStarts(newText), m, mg.map(([k, cnt]) => ({ kind: k, count: cnt })));
}

function tokenize(text, map, ids, startIdx) {
  // returns count; fills ids (Int32Array) from startIdx; map: Map<string,number>
  let n = startIdx;
  let s = 0;
  const L = text.length;
  while (s < L) {
    const nl = text.indexOf('\n', s);
    let line, next;
    if (nl === -1) { line = text.slice(s); next = L; }
    else { line = text.slice(s, nl + 1); next = nl + 1; }
    let id = map.get(line);
    if (id === undefined) { id = map.size; map.set(line, id); }
    ids[n++] = id;
    s = next;
  }
  return n;
}

function myersForward(a, n, b, m) {
  const Vs = [];
  // d = 0
  let v0 = new Int32Array(1);
  let x = 0;
  while (x < n && x < m && a[x] === b[x]) x++;
  v0[0] = x;
  Vs.push(v0);
  if (x === n && x === m) return { D: 0, Vs };
  const maxD = n + m;
  for (let d = 1; d <= maxD; d++) {
    const vd = new Int32Array(2 * d + 1);
    vd.fill(-1);
    const vprev = Vs[d - 1];
    for (let k = -d; k <= d; k += 2) {
      // deletion candidate from k-1: index (k-1)+(d-1) = k+d-2
      const delX = vprev[k + d - 2]; // -1 if unreachable/out of range handled by bounds below
      const insX = (k + d <= 2 * d - 2) ? vprev[k + d] : -1; // index (k+1)+(d-1)=k+d
      let x;
      const delValid = (k - 1 >= -(d - 1) && k - 1 <= d - 1) && delX >= 0 && delX < n;
      const insValid = (k + 1 >= -(d - 1) && k + 1 <= d - 1) && insX >= 0 && (insX - k) <= m;
      if (!delValid && !insValid) continue;
      if (delValid && (!insValid || delX + 1 >= insX)) x = delX + 1;
      else x = insX;
      let y = x - k;
      while (x < n && y < m && a[x] === b[y]) { x++; y++; }
      vd[k + d] = x;
      if (x === n && y === m) { Vs.push(vd); return { D: d, Vs }; }
    }
    Vs.push(vd);
  }
  throw new Error('no path');
}

function myersRuns(a, n, b, m, D, Vs) {
  const rev = []; // reversed ops: {kind,count}
  let k = n - m;
  let xEnd = Vs[D][k + D];
  for (let d = D; d >= 1; d--) {
    const vprev = Vs[d - 1];
    const delX = (k - 1 >= -(d - 1) && k - 1 <= d - 1) ? vprev[k + d - 2] : -1;
    const insX = (k + 1 >= -(d - 1) && k + 1 <= d - 1) ? vprev[k + d] : -1;
    const delValid = delX >= 0 && delX < n;
    const insValid = insX >= 0 && (insX - k) <= m;
    let isDel;
    let xPre;
    if (delValid && (!insValid || delX + 1 >= insX)) { isDel = true; xPre = delX + 1; }
    else { isDel = false; xPre = insX; }
    const keep = xEnd - xPre;
    if (keep > 0) rev.push({ kind: 0, count: keep });
    rev.push({ kind: isDel ? 1 : 2, count: 1 });
    xEnd = isDel ? delX : insX;
    k = isDel ? k - 1 : k + 1;
  }
  const keep0 = xEnd; // Vs[0][0]
  if (keep0 > 0) rev.push({ kind: 0, count: keep0 });
  rev.reverse();
  // merge adjacent same-kind
  const runs = [];
  for (const r of rev) {
    const last = runs[runs.length - 1];
    if (last && last.kind === r.kind) last.count += r.count;
    else runs.push({ kind: r.kind, count: r.count });
  }
  return runs;
}

function formatPatch(aText, aStarts, n, bText, bStarts, m, runs) {
  // runs over full texts: {kind 0 keep,1 del,2 ins, count}
  let deleted = 0, inserted = 0;
  const changes = [];
  let o = 0, p = 0;
  for (const r of runs) {
    if (r.kind === 0) { o += r.count; p += r.count; continue; }
    let c = changes[changes.length - 1];
    if (!c || c.o + c.dels !== o || c.p + c.ins !== p) { c = { o, p, dels: 0, ins: 0 }; changes.push(c); }
    if (r.kind === 1) { c.dels += r.count; o += r.count; deleted += r.count; }
    else { c.ins += r.count; p += r.count; inserted += r.count; }
  }
  const hunks = [];
  for (const c of changes) {
    const h = hunks[hunks.length - 1];
    const prev = h ? h[h.length - 1] : undefined;
    if (prev !== undefined && c.o - (prev.o + prev.dels) <= 6) h.push(c);
    else hunks.push([c]);
  }
  const out = [`makefun-diff/1 old=${n} new=${m} hunks=${hunks.length} deleted=${deleted} inserted=${inserted}\n`];
  const written = (op, text, s, e) => {
    if (e > s && text[e - 1] === '\n') out.push(op + text.slice(s, e));
    else out.push(op + text.slice(s, e) + '\n%\n');
  };
  for (const h of hunks) {
    const first = h[0], last = h[h.length - 1];
    const oldStart = Math.max(0, first.o - 3);
    const newStart = first.p - (first.o - oldStart);
    const after = Math.min(3, n - (last.o + last.dels));
    const oldEnd = last.o + last.dels + after;
    const newEnd = last.p + last.ins + after;
    out.push(`@ ${oldStart + 1} ${oldEnd - oldStart} ${newStart + 1} ${newEnd - newStart}\n`);
    let at = oldStart;
    for (const c of h) {
      for (; at < c.o; at++) written('=', aText, aStarts[at], at + 1 < n ? aStarts[at + 1] : aText.length);
      for (let i = 0; i < c.dels; i++) written('-', aText, aStarts[c.o + i], c.o + i + 1 < n ? aStarts[c.o + i + 1] : aText.length);
      for (let i = 0; i < c.ins; i++) written('+', bText, bStarts[c.p + i], c.p + i + 1 < m ? bStarts[c.p + i + 1] : bText.length);
      at = c.o + c.dels;
    }
    for (; at < oldEnd; at++) written('=', aText, aStarts[at], at + 1 < n ? aStarts[at + 1] : aText.length);
  }
  return out.join('');
}

function lisIndices(js) {
  const n = js.length;
  const tails = [];      // tails[len] = index in js of smallest tail of an inc subseq of length len+1
  const prev = new Int32Array(n).fill(-1);
  for (let i = 0; i < n; i++) {
    const v = js[i];
    let lo = 0, hi = tails.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (js[tails[mid]] < v) lo = mid + 1; else hi = mid; }
    if (lo > 0) prev[i] = tails[lo - 1];
    if (lo === tails.length) tails.push(i); else tails[lo] = i;
  }
  const out = [];
  let cur = tails.length ? tails[tails.length - 1] : -1;
  while (cur !== -1) { out.push(cur); cur = prev[cur]; }
  out.reverse();
  return out;
}

function segmentedRuns(a2, n2, b2, m2, mapSize) {
  const freqA = new Int32Array(mapSize);
  const freqB = new Int32Array(mapSize);
  for (let i = 0; i < n2; i++) freqA[a2[i]]++;
  for (let j = 0; j < m2; j++) freqB[b2[j]]++;
  const posB = new Int32Array(mapSize).fill(-1);
  for (let j = 0; j < m2; j++) if (freqB[b2[j]] === 1) posB[b2[j]] = j;
  const candI = [], candJ = [];
  for (let i = 0; i < n2; i++) {
    const id = a2[i];
    if (freqA[id] === 1 && freqB[id] === 1) { candI.push(i); candJ.push(posB[id]); }
  }
  const lis = lisIndices(candJ);
  const anchors = lis.map(ix => [candI[ix], candJ[ix]]); // sorted by i, j increasing
  // Guard filter: keep anchor only if no cross-match values in the double-gap window
  // window: (prevKept_i .. nextLis_i) x (prevKept_j .. nextLis_j)
  const kept = [];
  for (let s = 0; s < anchors.length; s++) {
    const [i, j] = anchors[s];
    const prev = kept.length ? kept[kept.length - 1] : [-1, -1];
    const next = s + 1 < anchors.length ? anchors[s + 1] : [n2, m2];
    // set of a-values before i in window vs b-values after j in window
    let ok = true;
    {
      const set = new Set();
      for (let x = prev[0] + 1; x < i; x++) set.add(a2[x]);
      for (let y = j + 1; y < next[1] && ok; y++) if (set.has(b2[y])) ok = false;
    }
    if (ok) {
      const set = new Set();
      for (let x = i + 1; x < next[0]; x++) set.add(a2[x]);
      for (let y = prev[1] + 1; y < j && ok; y++) if (set.has(b2[y])) ok = false;
    }
    if (ok) kept.push([i, j]);
  }
  // ---- repair: drop anchor windows that inflate D (same rule as the WASM) ----
  function segDOf(pi, pj, ni, nj) {
    const sn = ni - pi - 1, sm = nj - pj - 1;
    if (sn === 0 || sm === 0) return sn + sm;
    return myersForward(a2.subarray(pi + 1, ni), sn, b2.subarray(pj + 1, nj), sm).D;
  }
  function segDsOf(list) {
    const out = []; let pi = -1, pj = -1;
    for (const [ni, nj] of [...list, [n2, m2]]) { out.push(segDOf(pi, pj, ni, nj)); pi = ni; pj = nj; }
    return out;
  }
  let cur = kept;
  for (let pass = 0; pass < 8; pass++) {
    const segDs = segDsOf(cur);
    let changed = false;
    for (let s = 0; s < segDs.length && !changed; s++) {
      if (segDs[s] < 6) continue;
      for (const dir of [1, -1]) {
        if (changed) break;
        for (const w of [1, 2, 4, 8, 16, 32, 64, 128, 256]) {
          const lo = dir === 1 ? s : s - w;
          const hi = dir === 1 ? s + w : s;
          if (lo < 0 || hi > cur.length) continue;
          const prevI = lo > 0 ? cur[lo - 1][0] : -1, prevJ = lo > 0 ? cur[lo - 1][1] : -1;
          const nextI = hi < cur.length ? cur[hi][0] : n2, nextJ = hi < cur.length ? cur[hi][1] : m2;
          const sn = nextI - prevI - 1, sm = nextJ - prevJ - 1;
          if (sn + sm > 1024) continue;
          let sum = 0; for (let t = lo; t <= hi; t++) sum += segDs[t];
          if (sum <= Math.abs(sn - sm)) continue;
          const merged = segDOf(prevI, prevJ, nextI, nextJ);
          if (merged >= 0 && merged < sum) {
            cur = cur.filter((_, ix) => ix < lo || ix >= hi);
            changed = true;
            break;
          }
        }
      }
    }
    if (!changed) break;
  }
  const keptFinal = cur;
  // Segments between kept anchors
  const runs = [];
  let pi = -1, pj = -1;
  const all = [...keptFinal, [n2, m2]];
  for (const [ni, nj] of all) {
    const sa = a2.subarray(pi + 1, ni), sb = b2.subarray(pj + 1, nj);
    const sn = ni - pi - 1, sm = nj - pj - 1;
    if (sn === 0 && sm === 0) { /* nothing */ }
    else if (sn === 0) { runs.push({ kind: 2, count: sm }); }
    else if (sm === 0) { runs.push({ kind: 1, count: sn }); }
    else {
      const { D, Vs } = myersForward(sa, sn, sb, sm);
      runs.push(...myersRuns(sa, sn, sb, sm, D, Vs));
    }
    if (ni < n2) runs.push({ kind: 0, count: 1 }); // the anchor line itself
    pi = ni; pj = nj;
  }
  // merge adjacent same-kind
  const merged = [];
  for (const r of runs) {
    const last = merged[merged.length - 1];
    if (last && last.kind === r.kind) last.count += r.count;
    else merged.push({ kind: r.kind, count: r.count });
  }
  return { runs: merged, anchors: anchors.length, kept: kept.length };
}
