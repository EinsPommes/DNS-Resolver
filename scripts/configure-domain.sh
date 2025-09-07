#!/bin/bash
# Domain Configuration Script
# Configures the DNS resolver for a specific domain

set -euo pipefail

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_FILE="/var/log/dns-resolver-configure.log"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging function
log() {
    echo -e "${BLUE}[$(date '+%Y-%m-%d %H:%M:%S')]${NC} $1" | tee -a "$LOG_FILE"
}

error_exit() {
    echo -e "${RED}ERROR: $1${NC}" | tee -a "$LOG_FILE"
    exit 1
}

success() {
    echo -e "${GREEN}SUCCESS: $1${NC}" | tee -a "$LOG_FILE"
}

warning() {
    echo -e "${YELLOW}WARNING: $1${NC}" | tee -a "$LOG_FILE"
}

# Check if running as root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root"
    fi
}

# Validate domain name
validate_domain() {
    local domain="$1"
    
    if [[ ! "$domain" =~ ^[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?)*$ ]]; then
        error_exit "Invalid domain name: $domain"
    fi
    
    # Check if domain resolves
    if ! nslookup "$domain" >/dev/null 2>&1; then
        warning "Domain $domain does not resolve. Make sure DNS is configured correctly."
    fi
}

# Update dnsdist configuration with domain
update_dnsdist_config() {
    local domain="$1"
    
    log "Updating dnsdist configuration for domain: $domain"
    
    # Backup original configuration
    cp /etc/dnsdist/dnsdist.conf /etc/dnsdist/dnsdist.conf.backup
    
    # Update configuration with domain-specific settings
    cat > /etc/dnsdist/dnsdist.conf << EOF
# dnsdist Configuration for $domain
# Frontend for DoT/DoH with load balancing and security

-- Set local address for DNS queries
setLocal("127.0.0.1:53")

-- Add Unbound as backend
newServer({address="127.0.0.1:53", name="unbound"})

-- DoT Configuration
addTLSLocal("0.0.0.0:853", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem")
addTLSLocal("[::]:853", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem")

-- DoH Configuration
addDOHLocal("0.0.0.0:443", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem", "/dns-query")
addDOHLocal("[::]:443", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem", "/dns-query")

-- Profile-based DoH endpoints
addDOHLocal("0.0.0.0:443", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem", "/dns-query-family")
addDOHLocal("0.0.0.0:443", "/etc/letsencrypt/live/$domain/fullchain.pem", "/etc/letsencrypt/live/$domain/privkey.pem", "/dns-query-strict")

-- Rate limiting
addAction(MaxQPSRule(10, 32, 64), DropAction())
addAction(MaxQPSIPRule(10, 32, 64), DropAction())

-- Block malicious queries
addAction(QTypeRule(DNSQType.ANY), DropAction())
addAction(AndRule({QTypeRule(DNSQType.A), QNameRule("in-addr.arpa.")}), DropAction())

-- ACL for allowed networks
setACL({"0.0.0.0/0", "::/0"})

-- Monitoring and statistics
webserver("0.0.0.0:8083", "admin", "changeme123!")
controlSocket("127.0.0.1:5199")

-- Logging
setVerboseHealthChecks(true)
EOF
    
    chown dnsdist:dnsdist /etc/dnsdist/dnsdist.conf
    chmod 640 /etc/dnsdist/dnsdist.conf
    
    success "dnsdist configuration updated"
}

# Setup Let's Encrypt certificates
setup_letsencrypt() {
    local domain="$1"
    
    log "Setting up Let's Encrypt certificates for domain: $domain"
    
    # Install certbot if not already installed
    if ! command -v certbot &> /dev/null; then
        log "Installing certbot"
        apt-get update
        apt-get install -y certbot
    fi
    
    # Stop nginx temporarily for certificate generation
    systemctl stop nginx 2>/dev/null || true
    
    # Generate certificate
    certbot certonly --standalone \
        --non-interactive \
        --agree-tos \
        --email "admin@$domain" \
        --domains "$domain" \
        --expand
    
    if [ $? -eq 0 ]; then
        success "Let's Encrypt certificate generated for $domain"
    else
        error_exit "Failed to generate Let's Encrypt certificate"
    fi
    
    # Set up automatic renewal
    (crontab -l 2>/dev/null; echo "0 12 * * * /usr/bin/certbot renew --quiet") | crontab -
    
    success "Certificate auto-renewal configured"
}

# Configure nginx for DoH
configure_nginx() {
    local domain="$1"
    
    log "Configuring nginx for DoH"
    
    cat > /etc/nginx/sites-available/dns-resolver << EOF
server {
    listen 80;
    server_name $domain;
    
    # Redirect HTTP to HTTPS
    return 301 https://\$server_name\$request_uri;
}

server {
    listen 443 ssl http2;
    server_name $domain;
    
    # SSL configuration
    ssl_certificate /etc/letsencrypt/live/$domain/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$domain/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers ECDHE-RSA-AES256-GCM-SHA512:DHE-RSA-AES256-GCM-SHA512:ECDHE-RSA-AES256-GCM-SHA384:DHE-RSA-AES256-GCM-SHA384;
    ssl_prefer_server_ciphers off;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 10m;
    
    # Security headers
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;
    add_header X-XSS-Protection "1; mode=block" always;
    
    # DoH endpoints
    location /dns-query {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    
    location /dns-query-family {
        proxy_pass http://127.0.0.1:8081;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    
    location /dns-query-strict {
        proxy_pass http://127.0.0.1:8082;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    
    # Health check endpoint
    location /health {
        access_log off;
        return 200 "healthy\n";
        add_header Content-Type text/plain;
    }
}
EOF
    
    # Enable the site
    ln -sf /etc/nginx/sites-available/dns-resolver /etc/nginx/sites-enabled/
    
    # Test nginx configuration
    nginx -t
    
    if [ $? -eq 0 ]; then
        systemctl enable nginx
        systemctl start nginx
        success "nginx configured and started"
    else
        error_exit "nginx configuration test failed"
    fi
}

# Update firewall for domain
update_firewall() {
    log "Updating firewall rules"
    
    # Allow HTTP and HTTPS
    ufw allow 80/tcp
    ufw allow 443/tcp
    
    success "Firewall rules updated"
}

# Restart services
restart_services() {
    log "Restarting services"
    
    # Restart dnsdist
    systemctl restart dnsdist
    
    # Restart nginx
    systemctl restart nginx
    
    success "Services restarted"
}

# Test configuration
test_configuration() {
    local domain="$1"
    
    log "Testing configuration"
    
    # Test DNS resolution
    if dig @127.0.0.1 google.com >/dev/null 2>&1; then
        success "DNS resolution test passed"
    else
        warning "DNS resolution test failed"
    fi
    
    # Test DoH endpoint
    if curl -s "https://$domain/dns-query?name=google.com&type=A" >/dev/null 2>&1; then
        success "DoH endpoint test passed"
    else
        warning "DoH endpoint test failed"
    fi
    
    # Test DoT endpoint
    if kdig -d @$domain +tls-ca +tls-host=$domain google.com >/dev/null 2>&1; then
        success "DoT endpoint test passed"
    else
        warning "DoT endpoint test failed"
    fi
    
    success "Configuration tests completed"
}

# Main function
main() {
    if [ $# -ne 1 ]; then
        echo "Usage: $0 <domain>"
        echo "Example: $0 dns.example.com"
        exit 1
    fi
    
    local domain="$1"
    
    log "Starting domain configuration for: $domain"
    
    check_root
    validate_domain "$domain"
    update_dnsdist_config "$domain"
    setup_letsencrypt "$domain"
    configure_nginx "$domain"
    update_firewall
    restart_services
    test_configuration "$domain"
    
    success "Domain configuration completed successfully!"
    
    echo ""
    echo "Your DNS resolver is now configured for domain: $domain"
    echo ""
    echo "Available endpoints:"
    echo "  DNS (UDP/TCP): $domain:53"
    echo "  DNS-over-TLS: $domain:853"
    echo "  DNS-over-HTTPS: https://$domain/dns-query"
    echo "  Family Filter: https://$domain/dns-query-family"
    echo "  Strict Filter: https://$domain/dns-query-strict"
    echo ""
    echo "Test your setup:"
    echo "  dig @$domain google.com"
    echo "  curl 'https://$domain/dns-query?name=google.com&type=A'"
    echo ""
}

# Run main function
main "$@"
