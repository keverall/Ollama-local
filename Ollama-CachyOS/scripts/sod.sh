#!/bin/bash
#============================================================================
# Title:            sod.sh
# Description:      Start of Day script for Ollama optimized environment
# Author:           Keverall
# Date:             2026-04-28
# Version:          1.0.0
# Usage:            ./scripts/sod.sh
# Requirements:     bash, ollama, docker, nvidia-smi (optional), curl
# Exit Codes:       0 - Success, 1 - Error
#============================================================================

set -euo pipefail

# Configuration
OLLAMA_HOST="${OLLAMA_HOST:-::}"  # Changed to :: to bind to both IPv4 and IPv6
OLLAMA_PORT="${OLLAMA_PORT:-11434}"
OLLAMA_BASE_URL="http://${OLLAMA_HOST}:${OLLAMA_PORT}"
QDRANT_PORT="${QDRANT_PORT:-6333}"
QDRANT_GRPC_PORT="${QDRANT_GRPC_PORT:-6334}"

# Logging
LOG_DIR="$(dirname "$0")/../logs"
LOG_FILE="${LOG_DIR}/ollama-cachyos-devops.log"
TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')"
echo "log directory: ${LOG_DIR}"
echo "log file: ${LOG_FILE}"

# Create logs directory if it doesn't exist
mkdir -p "${LOG_DIR}"

log() {
    echo "[$TIMESTAMP] $1" | tee -a "${LOG_FILE}"
}

log "Starting Ollama DevOps environment..."

# Check if running as root (needed for some operations)
if [[ $EUID -ne 0 ]]; then
    log "Warning: Not running as root. Some optimizations may not be available."
fi

# Check Ollama installation
if ! command -v ollama &> /dev/null; then
    log "Error: Ollama not found. Please install Ollama first."
    exit 1
fi

# Check Docker (for Qdrant)
if ! command -v docker &> /dev/null; then
    log "Error: Docker not found. Please install Docker first."
    exit 1
fi

# Check NVIDIA GPU
if ! command -v nvidia-smi &> /dev/null; then
    log "Warning: nvidia-smi not found. GPU optimizations may not be available."
else
    log "GPU Status:"
    nvidia-smi --query-gpu=name,driver_version,memory.total,memory.used,memory.free --format=csv,noheader | tee -a "${LOG_FILE}"
fi

# Start Ollama service with optimizations
log "Starting Ollama service..."
# Set environment variables for Ollama
export OLLAMA_HOST="$OLLAMA_HOST"
export OLLAMA_PORT="$OLLAMA_PORT"
# Optional: Set number of parallel workers (based on CPU cores)
export OLLAMA_NUM_PARALLEL=${OLLAMA_NUM_PARALLEL:-24}
# Optional: Set max loaded models (VRAM constrained)
export OLLAMA_MAX_LOADED_MODELS=${OLLAMA_MAX_LOADED_MODELS:-2}

# Start Ollama in background if not already running
if ! ollama ps &> /dev/null; then
    log "Starting Ollama server..."
    nohup ollama serve > /dev/null 2>&1 &
    # Wait for Ollama to start
    for i in {1..30}; do
        if curl -s "$OLLAMA_BASE_URL/api/version" &> /dev/null; then
            log "Ollama server started successfully."
            break
        fi
        sleep 1
        if [[ $i -eq 30 ]]; then
            log "Error: Ollama server failed to start."
            exit 1
        fi
    done
else
    log "Ollama server is already running."
fi

# Pull and create optimized models
log "Checking and pulling required models..."

# Function to check if model exists and pull/create if not
ensure_model() {
    local model_name="$1"
    local modfile_path="$2"
    
    if ollama list | grep -q "^$model_name "; then
        log "Model $model_name already exists."
    else
        log "Pulling/creating model $model_name..."
        if [[ -f "$modfile_path" ]]; then
            ollama create "$model_name" -f "$modfile_path"
        else
            ollama pull "$model_name"
        fi
        log "Model $model_name ready."
    fi
}

# Ensure models are available
ensure_model "qwen2.5:72b-instruct" "./modfiles/Qwen2.5-72B-instruct-GPU.modelfile"
ensure_model "qwen2.5:7b-instruct" "./modfiles/Qwen2.5-7B-instruct-GPU.modelfile"
ensure_model "nomic-embed-text:latest" "./modfiles/nomic-embed-text-GPU.modelfile"

# Warm up optimal models by running a simple inference to load them into memory
log "Warming up optimal models..."
if [[ -f "./modfiles/Qwen2.5-72B-instruct-GPU.modelfile" ]]; then
    log "Warming up qwen2.5:72b-instruct (optimal for quality)..."
    # Run a simple prompt to load the model into memory
    echo "Hello" | ollama run qwen2.5:72b-instruct > /dev/null 2>&1 || true
    log "qwen2.5:72b-instruct warmed up."
fi

if [[ -f "./modfiles/Qwen2.5-7B-instruct-GPU.modelfile" ]]; then
    log "Warming up qwen2.5:7b-instruct (optimal for speed)..."
    # Run a simple prompt to load the model into memory
    echo "Hello" | ollama run qwen2.5:7b-instruct > /dev/null 2>&1 || true
    log "qwen2.5:7b-instruct warmed up."
fi

# Start Qdrant using Docker Compose
log "Starting Qdrant vector database..."
cd "$(dirname "$0")/.."
if [[ ! -f "docker-compose.yml" ]]; then
    log "Error: docker-compose.yml not found. Please create it first."
    exit 1
fi

docker-compose up -d

# Wait for Qdrant to be ready
log "Waiting for Qdrant to be ready..."
for i in {1..30}; do
    if curl -s "http://localhost:${QDRANT_PORT}/ready" &> /dev/null; then
        log "Qdrant is ready."
        break
    fi
    sleep 1
    if [[ $i -eq 30 ]]; then
        log "Warning: Qdrant may not be ready yet. Continuing anyway."
        break
    fi
done

# Final status
log "=== Environment Started Successfully ==="
log "Ollama API: $OLLAMA_BASE_URL"
log "Qdrant API: http://localhost:${QDRANT_PORT}"
log "Qdrant Dashboard: http://localhost:${QDRANT_PORT}/dashboard"
log "Available Models:"
ollama list | tee -a "${LOG_FILE}"
log "Loaded Models:"
ollama ps | tee -a "${LOG_FILE}"

exit 0
