# Keeping Your DNS Resolver Safe

So you want to make sure your DNS resolver doesn't become a security nightmare? Good thinking. This guide covers all the security stuff and how to keep things locked down.

## Built-in Security Features

### 1. DNSSEC Validation
- **What it does**: Makes sure DNS responses are actually legit and haven't been tampered with
- **How it works**: Enabled by default in Unbound, checks cryptographic signatures
- **Check if it's working**: `unbound-control stats`

### 2. Rate Limiting
- **What it does**: Stops people from using your server for DNS amplification attacks
- **How it works**: Configured in dnsdist with MaxQPSRule - limits queries per second
- **Tuning**: Adjust the limits based on how much traffic you expect

### 3. Query Filtering
- **What it does**: Blocks malicious query types and patterns
- **What it blocks**:
  - ANY queries (these can be huge and cause problems)
  - Reverse DNS queries that don't make sense
  - QNAME minimization for privacy (reduces information leakage)

### 4. Access Control Lists (ACLs)
- **What it does**: Controls who can use your DNS server
- **How it works**: Set in dnsdist configuration
- **Default**: Open to everyone (you probably want to change this)

## Network Security

### Firewall Setup
```bash
# These ports need to be open for DNS to work
ufw allow 53/tcp    # DNS TCP
ufw allow 53/udp    # DNS UDP
ufw allow 443/tcp   # DoH
ufw allow 853/tcp   # DoT
ufw allow 22/tcp    # SSH (restrict this to your admin IPs!)

# These are optional monitoring ports (restrict access to these!)
ufw allow 8083/tcp  # dnsdist web interface
ufw allow 9090/tcp  # Prometheus
ufw allow 3000/tcp  # Grafana
```

### SSL/TLS Security
- **Certificates**: Let's Encrypt with automatic renewal (no manual work needed)
- **Protocols**: Only TLS 1.2 and 1.3 (the secure ones)
- **Ciphers**: Only strong cipher suites (no weak stuff)
- **HSTS**: HTTP Strict Transport Security enabled (forces HTTPS)

## Application Security

### Service Isolation
- **Users**: Dedicated system users (unbound, dnsdist)
- **Permissions**: Minimal required permissions
- **Chroot**: Unbound runs in chroot environment
- **Systemd**: Security hardening with NoNewPrivileges

### Input Validation
- **Query Sanitization**: All DNS queries validated
- **Domain Validation**: Malformed domains rejected
- **Size Limits**: Query size limits enforced

## Monitoring and Logging

### Security Monitoring
```bash
# Check for abuse patterns
journalctl -u dnsdist | grep -i "dropped\|blocked"

# Monitor rate limiting
dnsdist -c "showRules()"

# Check fail2ban status
fail2ban-client status dnsdist
```

### Log Analysis
- **Minimal Logging**: No personal data logged
- **Security Events**: Failed authentications, rate limits
- **Performance Metrics**: Query counts, response times

## Blocklist Security

### Source Validation
- **HTTPS Only**: All blocklist sources use HTTPS
- **Checksums**: Verify blocklist integrity
- **Regular Updates**: Daily automatic updates

### Content Filtering
- **Ad Blocking**: Blocks advertising domains
- **Malware Protection**: Blocks known malicious domains
- **Tracking Protection**: Blocks tracking domains
- **Optional Adult Content**: Family-friendly filtering

## Best Practices

### 1. Regular Updates
```bash
# Update system packages
apt update && apt upgrade

# Update blocklists (automatic)
systemctl status blocklist-update.timer

# Renew certificates (automatic)
certbot renew --dry-run
```

### 2. Access Control
```bash
# Restrict SSH access
ufw allow from YOUR_IP to any port 22

# Restrict monitoring interfaces
ufw allow from YOUR_IP to any port 8083
ufw allow from YOUR_IP to any port 9090
```

### 3. Backup and Recovery
```bash
# Backup configurations
tar -czf dns-backup-$(date +%Y%m%d).tar.gz \
    /etc/unbound/ \
    /etc/dnsdist/ \
    /etc/letsencrypt/

# Test recovery procedures
systemctl stop unbound dnsdist
# ... test recovery steps ...
systemctl start unbound dnsdist
```

## Threat Mitigation

### 1. DNS Amplification Attacks
- **Rate Limiting**: Prevents query flooding
- **Query Filtering**: Blocks amplification vectors
- **Response Size Limits**: Limits response sizes

### 2. Cache Poisoning
- **DNSSEC**: Validates response authenticity
- **Randomization**: Randomizes query IDs and ports
- **Source Port Randomization**: Prevents prediction

### 3. Information Disclosure
- **Minimal Logging**: No personal data in logs
- **Query Anonymization**: QNAME minimization
- **Response Filtering**: Hides internal information

## Compliance and Privacy

### GDPR Compliance
- **No Personal Data**: System doesn't log personal information
- **Data Minimization**: Only essential data collected
- **Right to Erasure**: No persistent personal data stored

### Privacy by Design
- **QNAME Minimization**: Reduces information leakage
- **No Logging**: Query content not logged
- **Anonymized Metrics**: Only aggregate statistics

## Incident Response

### 1. DDoS Attack
```bash
# Check attack patterns
netstat -an | grep :53 | wc -l

# Increase rate limits temporarily
# Edit /etc/dnsdist/dnsdist.conf
addAction(MaxQPSRule(5, 16, 32), DropAction())

# Restart dnsdist
systemctl restart dnsdist
```

### 2. Certificate Compromise
```bash
# Revoke certificate
certbot revoke --cert-path /etc/letsencrypt/live/domain/cert.pem

# Generate new certificate
certbot certonly --standalone -d domain
```

### 3. Service Compromise
```bash
# Stop all services
systemctl stop dnsdist unbound nginx

# Check for unauthorized changes
git status /etc/unbound/
git status /etc/dnsdist/

# Restore from backup
tar -xzf dns-backup-YYYYMMDD.tar.gz -C /
```

## Security Checklist

### Initial Setup
- [ ] Firewall configured correctly
- [ ] SSL certificates installed
- [ ] Rate limiting configured
- [ ] Access controls set
- [ ] Monitoring enabled

### Regular Maintenance
- [ ] System packages updated
- [ ] Certificates renewed
- [ ] Blocklists updated
- [ ] Logs reviewed
- [ ] Security patches applied

### Incident Preparedness
- [ ] Backup procedures tested
- [ ] Recovery procedures documented
- [ ] Contact information updated
- [ ] Monitoring alerts configured
- [ ] Incident response plan ready

## Security Contacts

### Internal
- System Administrator: admin@yourdomain.com
- Security Team: security@yourdomain.com

### External
- Let's Encrypt: https://letsencrypt.org/docs/
- Unbound Security: https://nlnetlabs.nl/projects/unbound/about/
- dnsdist Security: https://dnsdist.org/

## Security Updates

### Subscribe to Security Advisories
- Unbound: https://nlnetlabs.nl/projects/unbound/about/
- dnsdist: https://dnsdist.org/
- Debian/Ubuntu: https://security.debian.org/
- Let's Encrypt: https://letsencrypt.org/docs/

### Regular Security Reviews
- Monthly: Review logs and metrics
- Quarterly: Update security configurations
- Annually: Full security audit
