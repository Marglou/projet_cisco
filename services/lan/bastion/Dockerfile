# Bastion SSH du lab : rebond unique vers l'administration de vm-dmz (SEC-04).
# Image minimale construite ici plutôt qu'une image tierce : toute la configuration est lisible et versionnée.
FROM alpine:3.22

# hadolint ignore=DL3018
RUN apk add --no-cache openssh-server \
 && adduser -D -H -h /nonexistent -s /sbin/nologin jump \
 # compte sans mot de passe mais NON verrouillé (sinon sshd refuse aussi les clés)
 && sed -i 's/^jump:!/jump:*/' /etc/shadow \
 && rm -f /etc/ssh/ssh_host_* \
 && install -d -m 755 /etc/ssh/authorized_keys /etc/ssh/keys /var/log/sshd

COPY sshd_config /etc/ssh/sshd_config
COPY entrypoint.sh /usr/local/bin/entrypoint.sh

EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
