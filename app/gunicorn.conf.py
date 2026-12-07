import os

bind = f"0.0.0.0:{os.getenv('PORT', '8080')}"
# One worker process keeps Prometheus metrics simple (no multiprocess mode);
# threads handle concurrency. Scale out happens with pods (HPA), not workers.
workers = int(os.getenv("GUNICORN_WORKERS", "1"))
threads = int(os.getenv("GUNICORN_THREADS", "8"))
worker_class = "gthread"
# Root filesystem is read-only in Kubernetes; /dev/shm is always writable.
worker_tmp_dir = "/dev/shm"
timeout = 30
graceful_timeout = 20
keepalive = 5
accesslog = "-"
errorlog = "-"
loglevel = os.getenv("LOG_LEVEL", "info")
