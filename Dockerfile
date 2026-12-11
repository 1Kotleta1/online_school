FROM postgres:17-bookworm

RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 python3-venv ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m venv /opt/school-python \
    && useradd --uid 10001 --create-home school \
    && install -d -o school -g school /backups

ENV PATH="/opt/school-python/bin:/usr/lib/postgresql/17/bin:$PATH" \
    PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 MPLCONFIGDIR=/tmp/school-mpl
WORKDIR /school
COPY requirements-ci.txt ./
RUN pip install --no-cache-dir -r requirements-ci.txt
COPY . ./
USER school
ENTRYPOINT []
CMD ["python", "deploy/serve.py", "core"]
