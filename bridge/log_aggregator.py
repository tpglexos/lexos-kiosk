#!/usr/bin/env python3
"""
LexiconOS Unified Log Center
Monitorea multiples archivos de log en tiempo real y los centraliza en un archivo maestro rotativo.
"""

import time
import os
import threading
import logging
from logging.handlers import RotatingFileHandler

LOG_SOURCES = {
    "EFEM-CELL": "/opt/lexicon/efem_cell.log",
    "EFEM-LAUNCH": "/opt/lexicon/efem_launch.log",
    "BUNKER": "/tmp/bnk_crash.log",
    "Z0-CORE": "/mnt/boot_log/baremetal_crash.log"
}

UNIFIED_LOG = "/opt/lexicon/logs/lexicon_unified.log"
MAX_BYTES = 5 * 1024 * 1024  # 5 MB
BACKUP_COUNT = 2

def setup_unified_logger():
    os.makedirs(os.path.dirname(UNIFIED_LOG), exist_ok=True)
    logger = logging.getLogger("LexiconLogCenter")
    logger.setLevel(logging.INFO)
    
    # Prevenir duplicados si se llama multiples veces
    if not logger.handlers:
        handler = RotatingFileHandler(
            UNIFIED_LOG, maxBytes=MAX_BYTES, backupCount=BACKUP_COUNT, encoding="utf-8"
        )
        # Formato: Fecha - [TAG] - Mensaje
        formatter = logging.Formatter('%(asctime)s %(message)s', datefmt='%Y-%m-%d %H:%M:%S')
        handler.setFormatter(formatter)
        logger.addHandler(handler)
        
    return logger

def tail_file(tag, filepath, logger):
    """Hace tail -F del archivo simulado y manda las lineas al logger central."""
    # Esperar a que el archivo exista
    while not os.path.exists(filepath):
        time.sleep(1)
        
    logger.info(f"[{tag}] --- STARTED MONITORING {filepath} ---")
    
    try:
        with open(filepath, 'r', encoding='utf-8', errors='replace') as f:
            # Ir al final del archivo para no leer el historial si no se quiere (opcional)
            # f.seek(0, os.SEEK_END)
            
            while True:
                line = f.readline()
                if not line:
                    time.sleep(0.1)
                    continue
                
                # Evitar lineas vacias
                line = line.strip()
                if line:
                    logger.info(f"[{tag}] {line}")
    except Exception as e:
        logger.info(f"[{tag}] --- ERROR MONITORING {filepath}: {e} ---")

def main():
    logger = setup_unified_logger()
    logger.info("[SYS] === LEXICON LOG CENTER STARTED ===")
    
    threads = []
    for tag, path in LOG_SOURCES.items():
        t = threading.Thread(target=tail_file, args=(tag, path, logger), daemon=True)
        t.start()
        threads.append(t)
        
    # Mantener el proceso principal vivo
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        logger.info("[SYS] === LEXICON LOG CENTER SHUTDOWN ===")

if __name__ == "__main__":
    main()
