#!/bin/bash
# =============================================================================
# zarco-x11-dictate — setup-dictation.sh
# Instala e configura ditado por voz no Ubuntu X11 (atalho CTRL+Alt+X)
# Usa: faster-whisper (offline) + xdotool + arecord
#
# IMPORTANTE: Faça login com a sessão "Ubuntu" (Xorg), NÃO "Ubuntu com Wayland".
# Na tela de login, clique no ícone ⚙️ e selecione "Ubuntu" antes de entrar.
# =============================================================================

set -e

VENV_DIR="$HOME/.dictation"
SCRIPT_DIR="$HOME/.local/bin"
AUDIO_FILE="/tmp/dictation_audio.wav"
PID_FILE="/tmp/dictation.pid"

# Cores para output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

info()    { echo -e "${GREEN}[INFO]${NC} $1"; }
warning() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error()   { echo -e "${RED}[ERRO]${NC} $1"; exit 1; }

# =============================================================================
# 1. DEPENDÊNCIAS DO SISTEMA
# =============================================================================
install_dependencies() {
    info "Instalando dependências do sistema..."

    # Remove PPAs problemáticos que não suportam Ubuntu Noble
    if ls /etc/apt/sources.list.d/*gnome3* &>/dev/null; then
        info "Removendo PPA gnome3-team incompatível..."
        sudo rm -f /etc/apt/sources.list.d/*gnome3*
    fi

    # Atualiza repositórios (suprime erros de PPAs antigos)
    sudo apt-get update -qq 2>&1 | grep -v "ppa.launchpadcontent.net" | grep -v "não tem um arquivo Release" || true

    sudo apt-get install -y \
        python3 \
        python3-pip \
        python3-venv \
        xdotool \
        xclip \
        alsa-utils \
        ffmpeg \
        libnotify-bin \
        2>/dev/null

    info "Dependências instaladas."
}

# =============================================================================
# 2. AMBIENTE PYTHON + faster-whisper
# =============================================================================
install_python_env() {
    info "Criando ambiente Python em $VENV_DIR ..."
    python3 -m venv "$VENV_DIR"
    "$VENV_DIR/bin/pip" install --upgrade pip -q
    info "Instalando faster-whisper (pode demorar na primeira vez)..."
    "$VENV_DIR/bin/pip" install faster-whisper -q
    info "faster-whisper instalado."
}

# =============================================================================
# 3. SCRIPT DE TRANSCRIÇÃO
# =============================================================================
create_transcribe_script() {
    info "Criando script de transcrição..."
    mkdir -p "$SCRIPT_DIR"

    cat > "$SCRIPT_DIR/dictation-transcribe.py" << 'PYEOF'
#!/usr/bin/env python3
import os, sys

# Limita threads ANTES de importar faster-whisper (CTranslate2/OpenMP leem isso na inicialização)
cpu_threads = max(2, (os.cpu_count() or 4) // 2)
os.environ.setdefault("OMP_NUM_THREADS", str(cpu_threads))
os.environ.setdefault("MKL_NUM_THREADS", str(cpu_threads))
os.environ.setdefault("OPENBLAS_NUM_THREADS", str(cpu_threads))

from faster_whisper import WhisperModel

audio_file = sys.argv[1] if len(sys.argv) > 1 else "/tmp/dictation_audio.wav"

# "base" é um bom equilíbrio entre velocidade e precisão em PT, com baixa pressão de memória
# Troque por "small"/"medium" se tiver RAM/swap sobrando, ou "tiny" para mais velocidade
model = WhisperModel(
    "base",
    device="cpu",
    compute_type="int8",
    cpu_threads=cpu_threads,
    num_workers=1,
)

segments, info = model.transcribe(audio_file, beam_size=5, language="pt")

text = " ".join(seg.text.strip() for seg in segments)
print(text, end="")
PYEOF

    chmod +x "$SCRIPT_DIR/dictation-transcribe.py"
    info "Script de transcrição criado."
}

# =============================================================================
# 4. SCRIPTS DE CONTROLE (start / stop / toggle)
# =============================================================================
create_control_scripts() {
    info "Criando scripts de controle..."

    # --- dictation-start ---
    cat > "$SCRIPT_DIR/dictation-start" << STARTEOF
#!/bin/bash
AUDIO_FILE="$AUDIO_FILE"
PID_FILE="$PID_FILE"
VENV_DIR="$VENV_DIR"

# Já está gravando?
if [ -f "\$PID_FILE" ]; then
    notify-send -i microphone "Ditado" "Já está gravando..." -t 1500
    exit 0
fi

notify-send -i microphone "Ditado" "🎙️ Gravando... (CTRL+Alt+X para parar)" -t 2000

# Grava até receber sinal
arecord -f cd -r 16000 -c 1 -t wav "\$AUDIO_FILE" -q &
echo \$! > "\$PID_FILE"
STARTEOF

    # --- dictation-stop (usa daemon via socket; fallback para spawn standalone) ---
    cat > "$SCRIPT_DIR/dictation-stop" << STOPEOF
#!/bin/bash
AUDIO_FILE="$AUDIO_FILE"
PID_FILE="$PID_FILE"
SOCKET="/tmp/dictation-daemon.sock"
VENV_DIR="$VENV_DIR"
CLIENT="$SCRIPT_DIR/dictation-client.py"
TRANSCRIBE_FALLBACK="$SCRIPT_DIR/dictation-transcribe.py"
LOG_DIR="\$HOME/dictations"
LOG_FILE="\$LOG_DIR/dictations.txt"

if [ ! -f "\$PID_FILE" ]; then
    notify-send -i dialog-warning "Ditado" "Nenhuma gravação ativa." -t 1500
    exit 0
fi

kill \$(cat "\$PID_FILE") 2>/dev/null
rm -f "\$PID_FILE"
sleep 0.3

notify-send -i system-search "Ditado" "⏳ Transcrevendo..." -t 3000

# Caminho rápido: daemon ativo → socket (sem cold-start)
if [ -S "\$SOCKET" ]; then
    TEXT=\$("\$VENV_DIR/bin/python3" "\$CLIENT" "\$AUDIO_FILE" 2>/dev/null)
else
    # Fallback (lento): spawn python + carrega modelo do zero
    notify-send -i dialog-warning "Ditado" "⚠️ Daemon offline — modo lento" -t 2000
    TEXT=\$(nice -n 19 ionice -c 3 "\$VENV_DIR/bin/python3" "\$TRANSCRIBE_FALLBACK" "\$AUDIO_FILE" 2>/dev/null)
fi

if [ -n "\$TEXT" ]; then
    TEXT=\$(echo "\$TEXT" | sed 's/^ *//')

    # 1. Digita na janela ativa
    xdotool type --clearmodifiers --delay 5 -- "\$TEXT"

    # 2. Copia para o clipboard (se xclip disponível)
    if command -v xclip >/dev/null 2>&1; then
        printf '%s' "\$TEXT" | xclip -selection clipboard
    fi

    # 3. Anexa no log com timestamp (~/dictations/dictations.txt)
    mkdir -p "\$LOG_DIR"
    printf '[%s] %s\n' "\$(date '+%Y-%m-%d %H:%M:%S')" "\$TEXT" >> "\$LOG_FILE"

    notify-send -i emblem-default "Ditado" "✅ \$TEXT" -t 3000
else
    notify-send -i dialog-error "Ditado" "❌ Nenhum texto detectado." -t 2000
fi

rm -f "\$AUDIO_FILE"
STOPEOF

    # --- dictation-toggle (chamado pelo atalho) ---
    cat > "$SCRIPT_DIR/dictation-toggle" << TOGGLEEOF
#!/bin/bash
PID_FILE="$PID_FILE"

if [ -f "\$PID_FILE" ]; then
    "$SCRIPT_DIR/dictation-stop"
else
    "$SCRIPT_DIR/dictation-start"
fi
TOGGLEEOF

    chmod +x "$SCRIPT_DIR/dictation-start"
    chmod +x "$SCRIPT_DIR/dictation-stop"
    chmod +x "$SCRIPT_DIR/dictation-toggle"

    info "Scripts de controle criados em $SCRIPT_DIR."
}

# =============================================================================
# 4b. DAEMON PERSISTENTE (mantém o modelo Whisper em memória entre transcrições)
# =============================================================================
create_daemon() {
    info "Criando daemon persistente do Whisper..."

    cat > "$SCRIPT_DIR/dictation-daemon.py" << 'PYEOF'
#!/usr/bin/env python3
"""Daemon: mantém o modelo Whisper em memória; escuta requisições via socket Unix.
Cada request é só inferência (sem cold-start, sem realocar 600MB)."""
import os, socket, sys, signal

CPU_THREADS = 4
os.environ.setdefault("OMP_NUM_THREADS", str(CPU_THREADS))
os.environ.setdefault("MKL_NUM_THREADS", str(CPU_THREADS))
os.environ.setdefault("OPENBLAS_NUM_THREADS", str(CPU_THREADS))

from faster_whisper import WhisperModel

SOCKET_PATH = "/tmp/dictation-daemon.sock"

print("[daemon] Carregando modelo Whisper 'small'...", flush=True)
model = WhisperModel("small", device="cpu", compute_type="int8",
                    cpu_threads=CPU_THREADS, num_workers=1)
print("[daemon] Modelo pronto. Aguardando requisições.", flush=True)

try: os.unlink(SOCKET_PATH)
except FileNotFoundError: pass

server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(SOCKET_PATH)
os.chmod(SOCKET_PATH, 0o600)
server.listen(4)

def shutdown(*_):
    try: os.unlink(SOCKET_PATH)
    except: pass
    sys.exit(0)
signal.signal(signal.SIGTERM, shutdown)
signal.signal(signal.SIGINT, shutdown)

while True:
    try:
        conn, _ = server.accept()
        data = b""
        while True:
            chunk = conn.recv(4096)
            if not chunk: break
            data += chunk
        audio_path = data.decode("utf-8").strip()
        if not audio_path or not os.path.isfile(audio_path):
            conn.sendall(b""); conn.close(); continue
        # beam_size=1 (greedy): ~3x mais rápido, ~5x menos memória de beam buffer
        # vad_filter=True: corta silêncios → processa apenas trechos com voz,
        #                  reduzindo o pico de memória em áudios longos
        # condition_on_previous_text=False: não passa contexto anterior entre chunks
        segments, _ = model.transcribe(
            audio_path,
            language="pt",
            beam_size=1,
            vad_filter=True,
            vad_parameters={"min_silence_duration_ms": 500},
            condition_on_previous_text=False,
        )
        text = " ".join(seg.text.strip() for seg in segments)
        conn.sendall(text.encode("utf-8"))
        conn.close()
    except Exception as e:
        print(f"[daemon] Erro: {e}", file=sys.stderr, flush=True)
PYEOF

    cat > "$SCRIPT_DIR/dictation-client.py" << 'PYEOF'
#!/usr/bin/env python3
"""Cliente leve do daemon. Sem imports pesados — startup ~50ms."""
import os, socket, sys

SOCKET_PATH = "/tmp/dictation-daemon.sock"
audio_path = sys.argv[1] if len(sys.argv) > 1 else "/tmp/dictation_audio.wav"

if not os.path.exists(SOCKET_PATH):
    sys.stderr.write("daemon não está rodando\n")
    sys.exit(2)

sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
sock.settimeout(60)
sock.connect(SOCKET_PATH)
sock.sendall(audio_path.encode("utf-8"))
sock.shutdown(socket.SHUT_WR)

buf = b""
while True:
    chunk = sock.recv(4096)
    if not chunk: break
    buf += chunk
sys.stdout.write(buf.decode("utf-8"))
PYEOF

    chmod +x "$SCRIPT_DIR/dictation-daemon.py" "$SCRIPT_DIR/dictation-client.py"

    # Serviço systemd do usuário (auto-start no login, prioridade mínima)
    SYSTEMD_DIR="$HOME/.config/systemd/user"
    mkdir -p "$SYSTEMD_DIR"
    cat > "$SYSTEMD_DIR/dictation-daemon.service" << UNITEOF
[Unit]
Description=Dictation Whisper Daemon (modelo 'small' em memória)
After=graphical-session.target

[Service]
Type=simple
ExecStart=$VENV_DIR/bin/python3 $SCRIPT_DIR/dictation-daemon.py
Restart=on-failure
RestartSec=5
# Prioridade mínima durante carga e inferência
Nice=19
IOSchedulingClass=idle
IOWeight=10
# Limite HARD via cgroup: máximo 4 cores. Vale para TODAS as threads OpenMP/MKL,
# garantindo que o sistema fique fluido mesmo durante transcrições longas.
CPUQuota=400%
# Candidato preferencial ao OOM killer se o sistema ficar sem memória
OOMScoreAdjust=500

[Install]
WantedBy=default.target
UNITEOF

    systemctl --user daemon-reload
    systemctl --user enable dictation-daemon.service >/dev/null 2>&1
    systemctl --user restart dictation-daemon.service
    info "Daemon habilitado e em execução."
}

# =============================================================================
# 4c. CPU GOVERNOR = performance (elimina freeze durante transcrição)
# =============================================================================
# Em 'powersave' (default do Ubuntu) o kernel demora ~0.5-2s para escalar a
# frequência sob carga. Durante esse intervalo, TODA a CPU fica lenta (incluindo
# Xorg/gnome-shell) → cursor congela. 'performance' mantém o clock alto sempre.
set_cpu_governor() {
    info "Configurando CPU governor para 'performance'..."

    local CURRENT
    CURRENT=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "unknown")
    if [ "$CURRENT" = "performance" ]; then
        info "Governor já está em 'performance'."
    fi

    # Cria serviço systemd persistente
    sudo tee /etc/systemd/system/cpu-governor-performance.service > /dev/null << 'UNITEOF'
[Unit]
Description=Set CPU governor to performance (evita freeze durante transcrição)
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for cpu in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do echo performance > "$cpu"; done'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNITEOF

    sudo systemctl daemon-reload
    sudo systemctl enable --now cpu-governor-performance.service >/dev/null 2>&1

    local NEW
    NEW=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo "unknown")
    info "Governor agora: $NEW (era: $CURRENT)"
}

# =============================================================================
# 5. ATALHO CTRL+Alt+X NO GNOME
# =============================================================================
register_shortcut() {
    info "Registrando atalho CTRL+F12 no GNOME..."

    SCHEMA="org.gnome.settings-daemon.plugins.media-keys"
    BASE="/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dictation/"

    # Verifica se já existe outro atalho customizado para não sobrescrever
    EXISTING=$(gsettings get $SCHEMA custom-keybindings 2>/dev/null || echo "@as []")

    if echo "$EXISTING" | grep -q "dictation"; then
        warning "Atalho de ditado já registrado, atualizando..."
    fi

    gsettings set $SCHEMA custom-keybindings "['${BASE}']"
    gsettings set "${SCHEMA}.custom-keybinding:${BASE}" name    "Ditado por Voz"
    gsettings set "${SCHEMA}.custom-keybinding:${BASE}" command "$SCRIPT_DIR/dictation-toggle"
    gsettings set "${SCHEMA}.custom-keybinding:${BASE}" binding "<Control><Alt>x"

    info "Atalho CTRL+Alt+X configurado!"
    warning "Se o atalho não funcionar de imediato, faça logout/login."
}

# =============================================================================
# 6. PRÉ-AQUECIMENTO DO MODELO (baixa o modelo Whisper na primeira vez)
# =============================================================================
warmup_model() {
    info "Baixando modelos Whisper 'base' (fallback) e 'small' (daemon)..."
    info "Isso pode demorar alguns minutos na primeira vez..."
    "$VENV_DIR/bin/python3" -c "
from faster_whisper import WhisperModel
print('Baixando base (~74MB)...')
WhisperModel('base', device='cpu', compute_type='int8')
print('Baixando small (~244MB)...')
WhisperModel('small', device='cpu', compute_type='int8')
print('Modelos prontos!')
"
    info "Modelos carregados e em cache."
}

# =============================================================================
# MAIN
# =============================================================================
echo ""
echo "============================================"
echo "  zarco-x11-dictate — Ditado por Voz       "
echo "  Requer login com Ubuntu (Xorg)!           "
echo "============================================"
echo ""

install_dependencies
install_python_env
create_transcribe_script
create_control_scripts
warmup_model
create_daemon
set_cpu_governor
register_shortcut

echo ""
echo "============================================"
echo -e "${GREEN}  Instalação concluída!${NC}"
echo "============================================"
echo ""
echo "  Como usar:"
echo "  → Pressione CTRL+Alt+X para INICIAR a gravação"
echo "  → Fale o que quiser"
echo "  → Pressione CTRL+Alt+X novamente para PARAR e digitar"
echo ""
echo "  Para trocar o idioma ou modelo, edite:"
echo "  $SCRIPT_DIR/dictation-transcribe.py"
echo ""
echo "  Modelos disponíveis: tiny | base | small | medium | large-v3"
echo "  (quanto maior, mais preciso e mais lento)"
echo "============================================"
echo ""
