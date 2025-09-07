# Your Own DNS Resolver

Ever wanted to run your own DNS server? This is a complete, production-ready DNS resolver that you can deploy on your own servers. No need to install anything on clients - just point them to your IP or DoT/DoH endpoint and you're good to go.

## What You Get

- **Full DNS Resolution**: Complete recursion with DNSSEC validation and all the bells and whistles
- **Modern Protocols**: Classic DNS, DNS-over-TLS (DoT), and DNS-over-HTTPS (DoH)
- **Smart Blocking**: Automatically filters out ads, malware, and tracking
- **Built-in Security**: Rate limiting, abuse protection, and query filtering
- **Monitoring**: Prometheus metrics and optional Grafana dashboard
- **Different Profiles**: Default, Family, and Strict - pick what works for you
- **IPv4 & IPv6**: Both protocols supported

## How It Works

```
Internet → dnsdist (DoT/DoH) → Unbound (Recursive Resolver) → Root Servers
                ↓
         Blocklist Filter
                ↓
         Rate Limiting & ACLs
```

The system uses two main components: **dnsdist** as the frontend for encrypted protocols and **Unbound** as the actual DNS resolver. Blocklists are automatically updated daily.

## Getting Started

1. **Clone and Install**:
   ```bash
   git clone https://github.com/EinsPommes/DNS-Resolver.git
   cd DNS-Resolver
   sudo ./scripts/install.sh
   ```

2. **Set Up Your Domain**:
   ```bash
   sudo ./scripts/configure-domain.sh yourdomain.com
   ```

3. **Start Everything Up**:
   ```bash
   sudo systemctl enable --now unbound dnsdist blocklist-update.timer
   ```

4. **Make Sure It's Working**:
   ```bash
   # Test regular DNS
   dig @yourdomain.com google.com
   
   # Test DoT (if you have kdig installed)
   kdig -d @yourdomain.com +tls-ca +tls-host=yourdomain.com google.com
   
   # Test DoH
   curl -H "Accept: application/dns-json" \
        "https://yourdomain.com/dns-query?name=google.com&type=A"
   ```

## What You Can Use

### DNS Endpoints

- **Regular DNS**: `yourdomain.com:53` (UDP/TCP)
- **DNS-over-TLS**: `yourdomain.com:853`
- **DNS-over-HTTPS**: `https://yourdomain.com/dns-query`

### Different Filtering Levels

- **Default**: `https://yourdomain.com/dns-query` (Blocks ads)
- **Family**: `https://yourdomain.com/dns-query-family` (Blocks ads + adult content)
- **Strict**: `https://yourdomain.com/dns-query-strict` (Maximum filtering)

## What You Need

- **OS**: Debian 11+ or Ubuntu 20.04+ (basically any modern Linux)
- **RAM**: At least 1GB, but 2GB+ is better
- **CPU**: One core works, but two or more is recommended
- **Storage**: 10GB should be plenty
- **Network**: A public IP with ports 53, 443, and 853 open

## Security Stuff

- Rate limiting stops people from abusing your server
- Query filtering blocks malicious requests
- DNSSEC validation makes sure responses are legit
- We don't log personal data (privacy first)
- Certificates renew themselves automatically with Let's Encrypt

## Keeping an Eye on Things

Check out Prometheus metrics at: `http://yourdomain.com:9090/metrics`

There's also a Grafana dashboard in `monitoring/grafana/` if you want pretty graphs.

## Keeping It Running

- Blocklists update themselves every day at 3 AM
- Certificates renew automatically
- Logs rotate automatically
- Update your system monthly (you know, the usual stuff)

## When Things Go Wrong

Check out the [Troubleshooting Guide](docs/troubleshooting.md) for common problems and how to fix them.

## License

MIT License - basically do whatever you want with it. See the LICENSE file for the boring legal details.
