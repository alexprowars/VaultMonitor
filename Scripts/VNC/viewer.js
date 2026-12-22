// Adapt noVNC's binary channel to the existing OpenSSH session in VaultMonitor.
// WebKit's message bridge accepts strings, not transferable ArrayBuffers.
import RFB from '@novnc/novnc';

function post(kind, data = '') {
    window.webkit.messageHandlers.vmConsole.postMessage({kind, data});
}

const channel = {
    binaryType: 'arraybuffer', protocol: 'binary', readyState: 'open',
    onopen: null, onmessage: null, onerror: null, onclose: null,
    send(bytes) {
        if (this.readyState !== 'open') return;
        bytesOut += bytes.length;
        // noVNC reuses its send buffer as soon as send returns.
        if (bytes.toBase64) return post('send', bytes.toBase64());
        let binary = '';
        for (let offset = 0; offset < bytes.length; offset += 8192) {
            binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
        }
        post('send', btoa(binary));
    },
    close() {
        if (this.readyState === 'closed') return;
        this.readyState = 'closed';
        queueMicrotask(() => this.onclose({wasClean: true, code: 1000, reason: ''}));
    },
};

// noVNC 1.7 does not expose a frame event, fractional zoom or a physical
// pixel size for SetDesktopSize. Keep the version-specific hooks here.
let settings = {mode: 'fit', zoom: 100, retina: false, fpsLimit: 0};
let connected = false, frames = 0, bytesIn = 0, bytesOut = 0;
let fps = 0, incoming = 0, outgoing = 0, sampleTime, sampleTimer;
let resizeTimer, requested, resizeState = 'off', resizeID = 0;
let hasFrame = false;

class ConsoleRFB extends RFB {
    // Pace incremental requests only. Keyboard, mouse, clipboard and partial
    // rectangles still go through as soon as the SSH stream delivers them.
    _normalMsg() {
        if (!settings.fpsLimit) return super._normalMsg();
        if (!this._FBU.rects) {
            if (this._sock.rQpeek8() !== 0) return super._normalMsg();
            this._sock.rQskipBytes(1); // FramebufferUpdate
        }
        const complete = this._framebufferUpdate();
        if (complete) this.requestUpdate();
        return complete;
    }

    _updateContinuousUpdates() {
        // While capped, keep even servers advertising push updates in pull mode.
        if (settings.fpsLimit) this._enabledContinuousUpdates = false;
        else super._updateContinuousUpdates();
    }

    requestUpdate() {
        if (this.updateTimer) return;
        const sendRequest = () => {
            this.updateTimer = null;
            if (!connected || this._enabledContinuousUpdates) return;
            this.lastRequest = performance.now();
            RFB.messages.fbUpdateRequest(this._sock, true, 0, 0, this._fbWidth, this._fbHeight);
        };
        const delay = settings.fpsLimit
            ? 1000 / settings.fpsLimit - (performance.now() - (this.lastRequest || 0)) : 0;
        if (delay > 0) this.updateTimer = setTimeout(sendRequest, Math.ceil(delay));
        else sendRequest();
    }

    changeRate() {
        const pending = this.updateTimer;
        clearTimeout(pending);
        this.updateTimer = null;
        if (settings.fpsLimit && this._enabledContinuousUpdates) {
            this._enabledContinuousUpdates = false;
            RFB.messages.enableContinuousUpdates(this._sock, false, 0, 0, this._fbWidth, this._fbHeight);
            this.requestUpdate();
        } else if (!settings.fpsLimit && this._supportsContinuousUpdates) {
            this._enabledContinuousUpdates = true;
            this._updateContinuousUpdates();
        } else if (pending) {
            this.requestUpdate();
        }
    }

    _updateScale() {
        if (settings.mode === 'native' || settings.mode === 'custom') {
            // Display.scale also converts pointer events back to guest pixels.
            const percent = settings.mode === 'native' ? 100 : settings.zoom;
            this._display.scale = percent / 100 / window.devicePixelRatio;
            this._fixScrollbars();
        } else {
            super._updateScale();
        }
    }

    _handleDataRect() {
        const complete = super._handleDataRect();
        if (complete && this._FBU.width && this._FBU.height) this.hasPixels = true;
        return complete;
    }

    _framebufferUpdate() {
        const complete = super._framebufferUpdate();
        if (complete && this.hasPixels) {
            this.hasPixels = false;
            frames++;
            if (!hasFrame) {
                hasFrame = true;
                report();
            }
        }
        return complete;
    }

    _resize(width, height) {
        const changed = width !== this._fbWidth || height !== this._fbHeight;
        super._resize(width, height);
        if (!connected || !changed) return;
        hasFrame = false;
        if (requested && matches(requested)) finishResize('applied');
        else if (resizeState === 'applied') finishResize('unchanged');
        report();
    }

    _handleExtendedDesktopSize() {
        const first = !this._supportsSetDesktopSize;
        if (!super._handleExtendedDesktopSize()) return false;
        if (first) scheduleResize();
        // QEMU status 4 means forwarded to the guest. Only the later
        // framebuffer change establishes that the driver honoured it.
        if (this._FBU.x === 1 && requested && !matches(requested) &&
            this._FBU.y !== 0 && this._FBU.y !== 4) finishResize('rejected');
        return true;
    }
}

const rfb = new ConsoleRFB(document.getElementById('screen'), channel, {shared: true});
rfb._canvas.style.flex = 'none';
rfb.scaleViewport = true;
rfb.showDotCursor = true;
rfb.background = '#101113';

function report() {
    if (!connected) return;
    post('metrics', JSON.stringify({
        width: rfb._fbWidth, height: rfb._fbHeight, hasFrame,
        targetWidth: requested?.w || 0, targetHeight: requested?.h || 0,
        resize: resizeState, resizeID, fps, incoming, outgoing, density: window.devicePixelRatio,
    }));
}

function sample() {
    const now = performance.now(), elapsed = Math.max(1, now - sampleTime);
    fps = Math.round(frames * 1000 / elapsed);
    incoming = Math.round(bytesIn * 1000 / elapsed);
    outgoing = Math.round(bytesOut * 1000 / elapsed);
    frames = bytesIn = bytesOut = 0;
    sampleTime = now;
    report();
}

function matches(size) {
    return size.w === rfb._fbWidth && size.h === rfb._fbHeight;
}

function finishResize(state) {
    resizeState = state;
    report();
}

function scheduleResize() {
    clearTimeout(resizeTimer);
    if (!connected || settings.mode !== 'dynamic') return;
    if (!rfb._supportsSetDesktopSize) {
        finishResize('unavailable');
        return;
    }
    resizeTimer = setTimeout(() => {
        const viewport = rfb._screenSize();
        if (viewport.w < 1 || viewport.h < 1 || !connected) return;
        // Stay within QEMU's VNC framebuffer bounds (ui/vnc.h). Keep the
        // aspect ratio on large displays and use CVT-aligned pixel widths.
        const factor = Math.min(settings.retina ? window.devicePixelRatio : 1,
                                5120 / viewport.w, 2160 / viewport.h);
        const w = Math.floor(viewport.w * factor / 8) * 8;
        const h = Math.floor(viewport.h * factor);
        if (w < 320 || h < 200) return;
        if (requested?.w === w && requested.h === h) return;
        requested = {w, h};
        resizeID++;
        if (matches(requested)) return finishResize('applied');
        finishResize('waiting');
        RFB.messages.setDesktopSize(rfb._sock, w, h, rfb._screenID, rfb._screenFlags);
    }, 320);
}

function updateViewport() {
    rfb.scaleViewport = settings.mode === 'fit' || settings.mode === 'dynamic';
    scheduleResize();
}

window.addEventListener('resize', updateViewport);
window.addEventListener('wheel', (event) => {
    if (!event.metaKey || rfb.scaleViewport) return;
    event.preventDefault();
    event.stopPropagation();
    rfb._screen.scrollBy(event.deltaX, event.deltaY);
}, {capture: true, passive: false});

rfb.addEventListener('connect', () => {
    connected = true;
    frames = bytesIn = bytesOut = 0;
    sampleTime = performance.now();
    sampleTimer = setInterval(sample, 1000);
    rfb.focus();
    post('connected');
    updateViewport();
    report();
});
rfb.addEventListener('credentialsrequired', ({detail}) => {
    post(detail.types.length === 1 && detail.types[0] === 'password' ? 'password' : 'unsupported');
});
rfb.addEventListener('serververification', () => post('unsupported'));
rfb.addEventListener('securityfailure', () => post('denied'));
rfb.addEventListener('disconnect', () => {
    connected = false;
    clearTimeout(rfb.updateTimer);
    clearInterval(sampleTimer);
    clearTimeout(resizeTimer);
    post('disconnected');
});
rfb.addEventListener('clipboard', ({detail: {text}}) => {
    if (text.length > 65536 || new TextEncoder().encode(text).length > 65536) {
        post('clipboardTooLarge');
    } else {
        post('clipboard', text);
    }
});

window.viewer = {
    configure(options) {
        if (options.mode !== settings.mode || options.retina !== settings.retina) {
            requested = null;
            resizeState = 'off';
        }
        const rateChanged = options.fpsLimit !== settings.fpsLimit;
        settings = options;
        if (connected && rateChanged) rfb.changeRate();
        rfb.qualityLevel = options.quality;
        rfb.compressionLevel = options.compression;
        updateViewport();
        report();
    },
    retryResize() {
        requested = null;
        scheduleResize();
    },
    async screenshot() {
        const canvas = rfb._canvas;
        if (!connected || !hasFrame || canvas.width * canvas.height > 33554432) return '';
        // The visible canvas contains the last presented frame, even when
        // the next image is still decoding in noVNC's back buffer.
        const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
        if (!blob || blob.size > 64 * 1024 * 1024) return '';
        return new Promise((resolve, reject) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result.split(',')[1]);
            reader.onerror = reject;
            reader.readAsDataURL(blob);
        });
    },
    receive(chunk) {
        const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(chunk)
            : Uint8Array.from(atob(chunk), c => c.charCodeAt(0));
        bytesIn += bytes.length;
        channel.onmessage({data: bytes.buffer});
    },
    authenticate(password) { rfb.sendCredentials({password}); },
    clipboard(text) {
        // The legacy protocol silently replaces non-Latin-1 text with '?'.
        // noVNC 1.7 exposes the negotiated extended format only on RFB.
        const extended = rfb._clipboardServerCapabilitiesFormats?.[1] &&
            rfb._clipboardServerCapabilitiesActions?.[1 << 27];
        if (!extended && /[^\x00-\xff]/.test(text)) return post('clipboardEncoding');
        rfb.clipboardPasteFrom(text);
    },
    async typeLine(text) {
        // Standard RFB keysyms work even in an installer. Avoid control
        // characters and never synthesize Enter or a paste shortcut.
        if (!/^[\x20-\x7e]{1,256}$/.test(text)) return;
        rfb.focus();
        let cancelled = false;
        const cancel = () => { cancelled = true; };
        window.addEventListener('blur', cancel);
        try {
            for (const char of text) {
                if (cancelled || channel.readyState !== 'open') break;
                const shift = /[A-Z~!@#$%^&*()_+{}:"<>?|]/.test(char);
                if (shift) rfb.sendKey(0xffe1, 'ShiftLeft', true);
                rfb.sendKey(char.charCodeAt(0));
                if (shift) rfb.sendKey(0xffe1, 'ShiftLeft', false);
                await new Promise(resolve => setTimeout(resolve, 16));
            }
        } finally {
            window.removeEventListener('blur', cancel);
            post('typed');
        }
    },
    press(keys) {
        if (channel.readyState !== 'open') return;
        rfb.focus();
        const held = [];
        try {
            for (const {code, symbol} of keys) {
                rfb.sendKey(symbol, code, true);
                held.push({code, symbol});
            }
        } finally {
            for (const {code, symbol} of held.reverse()) {
                rfb.sendKey(symbol, code, false);
            }
        }
    },
};
post('ready');
