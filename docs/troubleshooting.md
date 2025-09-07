# When Your DNS Resolver Acts Up

So your DNS resolver isn't working like it should? Don't worry, we've all been there. This guide will help you figure out what's going wrong and how to fix it.

## Common Problems (And How to Fix Them)

### 1. DNS Just Won't Work

**What you'll see:**
- `dig @yourdomain.com google.com` gives you nothing
- Your clients can't resolve any domain names

**Let's figure out what's wrong:**
```bash
# Is Unbound actually running?
systemctl status unbound

# Check what Unbound is complaining about
journalctl -u unbound -f

# Test if it works locally
dig @127.0.0.1 google.com
```

**How to fix it:**
- Make sure Unbound is running: `systemctl start unbound`
- Check if your config is messed up: `unbound-checkconf /etc/unbound/unbound.conf`
- See if the root hints file exists: `ls -la /var/lib/unbound/root.hints`

### 2. DoT/DoH Are Being Difficult

**What you'll see:**
- DoT connections just fail
- DoH requests give you errors
- SSL certificate problems

**Let's see what's going on:**
```bash
# Is dnsdist actually running?
systemctl status dnsdist

# Check if your SSL certificates are there
ls -la /etc/letsencrypt/live/yourdomain.com/

# Test DoT (if you have kdig)
kdig -d @yourdomain.com +tls-ca +tls-host=yourdomain.com google.com

# Test DoH
curl -v "https://yourdomain.com/dns-query?name=google.com&type=A"
```

**How to fix it:**
- Start dnsdist if it's not running: `systemctl start dnsdist`
- Check if your certificates are valid: `certbot certificates`
- Renew certificates if they're expired: `certbot renew`

### 3. Blocklists Won't Update

**What you'll see:**
- Domains that should be blocked are still working
- No new domains are getting blocked
- Blocklist update errors

**Let's check what's happening:**
```bash
# Is the update timer actually running?
systemctl status blocklist-update.timer

# Check what went wrong with the last update
journalctl -u blocklist-update.service

# Try running the update manually
/opt/dns-resolver/scripts/update-blocklists.sh
```

**How to fix it:**
- Make sure you have internet: `ping 8.8.8.8`
- Install Python dependencies: `pip3 install requests`
- Check if you're running out of disk space: `df -h`
- Look at the blocklist sources in the script - maybe one is down

### 4. High Memory Usage

**Symptoms:**
- System running out of memory
- Slow DNS responses
- OOM killer messages

**Diagnosis:**
```bash
# Check memory usage
free -h
ps aux --sort=-%mem | head

# Check Unbound memory
unbound-control stats | grep mem
```

**Solutions:**
- Adjust cache sizes in `/etc/unbound/unbound.conf`
- Reduce `msg-cache-size` and `rrset-cache-size`
- Restart services: `systemctl restart unbound dnsdist`

### 5. Rate Limiting Issues

**Symptoms:**
- Legitimate queries being dropped
- "rate limit exceeded" errors
- Inconsistent resolution

**Diagnosis:**
```bash
# Check dnsdist logs
journalctl -u dnsdist -f

# Check rate limiting rules
dnsdist -c "showRules()"
```

**Solutions:**
- Adjust rate limiting in `/etc/dnsdist/dnsdist.conf`
- Increase `MaxQPSRule` values
- Add trusted networks to ACL

## Log Analysis

### Unbound Logs
```bash
# Real-time logs
journalctl -u unbound -f

# Recent errors
journalctl -u unbound --since "1 hour ago" | grep -i error

# Query statistics
unbound-control stats
```

### dnsdist Logs
```bash
# Real-time logs
journalctl -u dnsdist -f

# Web interface
http://yourdomain.com:8083
```

### Blocklist Update Logs
```bash
# Update logs
tail -f /var/log/blocklist-update.log

# Service logs
journalctl -u blocklist-update.service
```

## Performance Tuning

### Unbound Optimization
```bash
# Edit /etc/unbound/unbound.conf
# Increase cache sizes for high-traffic servers
msg-cache-size: 200m
rrset-cache-size: 400m

# Adjust thread count based on CPU cores
num-threads: 8

# Enable prefetching for better performance
prefetch: yes
prefetch-key: yes
```

### dnsdist Optimization
```bash
# Edit /etc/dnsdist/dnsdist.conf
# Adjust rate limiting
addAction(MaxQPSRule(50, 64, 128), DropAction())

# Add more backends for load balancing
newServer({address="127.0.0.1:53", name="unbound1"})
newServer({address="127.0.0.1:53", name="unbound2"})
```

## Security Issues

### 1. DDoS Protection
```bash
# Check for abuse
netstat -an | grep :53 | wc -l

# Review fail2ban logs
journalctl -u fail2ban -f

# Check firewall rules
ufw status
```

### 2. Certificate Issues
```bash
# Check certificate expiration
certbot certificates

# Test certificate
openssl s_client -connect yourdomain.com:443 -servername yourdomain.com

# Renew certificates
certbot renew --dry-run
```

## Monitoring and Alerts

### Prometheus Metrics
```bash
# Check metrics endpoint
curl http://localhost:9090/metrics

# Start Prometheus exporter
python3 /opt/dns-resolver/monitoring/prometheus-exporter.py
```

### Grafana Dashboard
```bash
# Access Grafana
http://yourdomain.com:3000

# Import dashboard from monitoring/grafana/dashboard.json
```

## Emergency Recovery

### Complete Service Restart
```bash
# Stop all services
systemctl stop dnsdist unbound nginx

# Clear caches
rm -rf /var/cache/unbound/*
rm -rf /var/lib/unbound/*.cache

# Start services in order
systemctl start unbound
systemctl start dnsdist
systemctl start nginx
```

### Configuration Reset
```bash
# Restore original configurations
cp /etc/unbound/unbound.conf.backup /etc/unbound/unbound.conf
cp /etc/dnsdist/dnsdist.conf.backup /etc/dnsdist/dnsdist.conf

# Reload services
systemctl reload unbound dnsdist
```

## Getting Help

### Useful Commands
```bash
# System information
uname -a
cat /etc/os-release

# Service status
systemctl status unbound dnsdist nginx

# Network connectivity
ping 8.8.8.8
nslookup google.com

# Port availability
netstat -tlnp | grep -E ':(53|443|853)'
```

### Log Files
- Unbound: `/var/log/unbound.log`
- dnsdist: `/var/log/dnsdist.log`
- Blocklist updates: `/var/log/blocklist-update.log`
- Installation: `/var/log/dns-resolver-install.log`
- Configuration: `/var/log/dns-resolver-configure.log`

### Support Resources
- Unbound documentation: https://nlnetlabs.nl/projects/unbound/about/
- dnsdist documentation: https://dnsdist.org/
- Let's Encrypt documentation: https://letsencrypt.org/docs/
