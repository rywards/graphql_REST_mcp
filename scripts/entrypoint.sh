#!/bin/bash
set -e

if [ "${ENABLE_SSH}" = "true" ]; then
    if [ -n "${SSH_ROOT_PASSWORD}" ]; then
        echo "root:${SSH_ROOT_PASSWORD}" | chpasswd
    fi
    service ssh start
fi

exec uvicorn "${APP_MODULE:-app.main:app}" --host 0.0.0.0 --port 8000
