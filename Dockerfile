FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONUNBUFFERED=1

WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends curl openssh-server && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /var/run/sshd /var/lib/ssh && ssh-keygen -A
RUN sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
RUN sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config
RUN sed -i 's/^#\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' /etc/ssh/sshd_config
RUN printf "\nMatch User root\n    ForceCommand /usr/local/bin/require-password-change.sh\n" >> /etc/ssh/sshd_config

COPY requirements.txt ./requirements.txt
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
COPY scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY scripts/require-password-change.sh /usr/local/bin/require-password-change.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/require-password-change.sh

EXPOSE 8000
EXPOSE 22

CMD ["/usr/local/bin/entrypoint.sh"]
