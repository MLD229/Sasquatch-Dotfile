"""Visualiseur audio — lit la fifo cava (raw 20 bandes, 16-bit LE, ~30fps)
et expose des valeurs normalisées pour /api/viz."""

import os
import struct
import threading
import time

from config import CAVA_FIFO


class Viz:
    """Lit la fifo cava raw (20 bandes, 16-bit LE, ~30fps) et expose des
    valeurs normalisées pour /api/viz."""

    def __init__(self):
        self.lock = threading.Lock()
        self.vals = [0.0] * 20
        self._running = True
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()

    def stop(self):
        self._running = False

    def _loop(self):
        while self._running:
            try:
                if not os.path.exists(CAVA_FIFO):
                    time.sleep(1)
                    continue
                # O_RDWR : tenir aussi le bout écriture évite l'EOF quand
                # cava ferme (sinon boucle EOF / réouverture en course avec
                # l'ouverture écrivain de cava). Le remplacement de la fifo
                # par _stop/_start_cava (nouvel inode) est détecté par
                # comparaison d'inode ci-dessous.
                fd = os.open(CAVA_FIFO, os.O_RDWR | os.O_NONBLOCK)
                inode = os.fstat(fd).st_ino
                f = os.fdopen(fd, "rb", buffering=0)
                buf = b""
                idle = 0
                while self._running:
                    try:
                        chunk = f.read(4096)
                    except BlockingIOError:
                        chunk = None
                    if chunk is None:
                        # FileIO non-bloquant : None = rien à lire (pas EOF,
                        # qui rend b""). Confondre les deux fermait/rouvrait
                        # la fifo en boucle et le writer cava trouvait
                        # rarement un lecteur (ENXIO).
                        idle += 1
                        if idle % 25 == 0:  # ~0,5 s : fifo remplacée ?
                            try:
                                replaced = os.stat(CAVA_FIFO).st_ino != inode
                            except OSError:
                                replaced = True
                            if replaced:
                                with self.lock:
                                    self.vals = [0.0] * 20
                                break
                        time.sleep(0.02)
                        continue
                    idle = 0
                    if not chunk:
                        # EOF : l'écrivain (cava) a fermé. _stop_cava unlink
                        # la fifo et _start_cava la RECRÉE (nouvel inode) :
                        # rester sur ce fd = ancien inode, boucle EOF à
                        # 20 réveils/s, nouveau cava sans lecteur, barres
                        # gelées. On remet à zéro, on ferme, et la boucle
                        # externe rouvre le chemin courant.
                        with self.lock:
                            self.vals = [0.0] * 20
                        break
                    buf += chunk
                    while len(buf) >= 40:
                        frame, buf = buf[:40], buf[40:]
                        raw = struct.unpack("<20H", frame)
                        # cava raw 16-bit = 0..65535 (une division par 3000
                        # saturait à 1.0 en permanence → barres fausses).
                        # ^0.7 = bon contraste sans crête systématique.
                        vals = [min(1.0, (v / 65535.0) ** 0.7) for v in raw]
                        with self.lock:
                            self.vals = vals
                f.close()
                time.sleep(0.2)  # anti-boucle serrée si EOF immédiat répété
            except Exception:
                time.sleep(1)

    def get(self):
        with self.lock:
            return list(self.vals)
