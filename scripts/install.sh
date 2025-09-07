#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
INSTALL_DIR="/opt/dns-resolver"
LOG_FILE="/var/log/dns-resolver-install.log"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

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

check_root() {
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root"
    fi
}

detect_os() {
    if [ -f /etc/debian_version ]; then
        OS="debian"
        if grep -q "Ubuntu" /etc/os-release; then
            OS="ubuntu"
        fi
    elif [ -f /etc/redhat-release ]; then
        OS="redhat"
    else
        error_exit "Unsupported operating system"
    fi
    
    log "Detected OS: $OS"
}

update_system() {
    log "Updating system packages"
    
    if [ "$OS" = "debian" ] || [ "$OS" = "ubuntu" ]; then
        apt-get update
        apt-get upgrade -y
    elif [ "$OS" = "redhat" ]; then
        yum update -y
    fi
    
    success "System packages updated"
}

install_packages() {
    log "Installing required packages"
    
    if [ "$OS" = "debian" ] || [ "$OS" = "ubuntu" ]; then
        apt-get install -y \
            unbound \
            dnsdist \
            python3 \
            python3-pip \
            python3-requests \
            curl \
            wget \
            certbot \
            nginx \
            prometheus \
            grafana-server \
            ufw \
            fail2ban
    elif [ "$OS" = "redhat" ]; then
        yum install -y \
            unbound \
            dnsdist \
            python3 \
            python3-pip \
            curl \
            wget \
            certbot \
            nginx \
            prometheus \
            grafana \
            firewalld \
            fail2ban
    fi
    
    success "Required packages installed"
}

create_users() {
    log "Creating system users"
    
    if ! id "unbound" &>/dev/null; then
        useradd -r -s /bin/false -d /var/lib/unbound unbound
    fi
    
    if ! id "dnsdist" &>/dev/null; then
        useradd -r -s /bin/false -d /var/lib/dnsdist dnsdist
    fi
    
    if ! id "prometheus" &>/dev/null; then
        useradd -r -s /bin/false -d /var/lib/prometheus prometheus
    fi
    
    success "System users created"
}

setup_directories() {
    log "Setting up directories"
    
    mkdir -p "$INSTALL_DIR"
    mkdir -p /etc/unbound/blocklists
    mkdir -p /var/lib/unbound
    mkdir -p /var/cache/blocklists
    mkdir -p /var/log/dns-resolver
    mkdir -p /var/lib/prometheus
    
    chown -R unbound:unbound /var/lib/unbound
    chown -R unbound:unbound /etc/unbound
    chown -R dnsdist:dnsdist /var/lib/dnsdist
    chown -R prometheus:prometheus /var/lib/prometheus
    
    success "Directories created and permissions set"
}

install_configs() {
    log "Installing configuration files"
    
    cp "$PROJECT_DIR/configs/unbound.conf" /etc/unbound/
    chown unbound:unbound /etc/unbound/unbound.conf
    chmod 640 /etc/unbound/unbound.conf
    
    cp "$PROJECT_DIR/configs/dnsdist.conf" /etc/dnsdist/
    chown dnsdist:dnsdist /etc/dnsdist/dnsdist.conf
    chmod 640 /etc/dnsdist/dnsdist.conf
    
    cp -r "$PROJECT_DIR/scripts" "$INSTALL_DIR/"
    cp -r "$PROJECT_DIR/monitoring" "$INSTALL_DIR/"
    chmod +x "$INSTALL_DIR/scripts"/*.sh
    chmod +x "$INSTALL_DIR/scripts"/*.py
    
    success "Configuration files installed"
}

install_systemd() {
    log "Installing systemd services"
    
    cp "$PROJECT_DIR/systemd"/*.service /etc/systemd/system/
    cp "$PROJECT_DIR/systemd"/*.timer /etc/systemd/system/
    cp "$PROJECT_DIR/configs/logrotate-dns" /etc/logrotate.d/dns-resolver
    
    systemctl daemon-reload
    
    systemctl enable unbound
    systemctl enable dnsdist
    systemctl enable blocklist-update.timer
    systemctl enable prometheus-exporter
    
    success "Systemd services installed and enabled"
}

setup_ssl() {
    log "Setting up SSL certificates"
    
    mkdir -p /etc/ssl/certs
    mkdir -p /etc/ssl/private
    
    openssl req -x509 -newkey rsa:4096 -keyout /etc/ssl/private/dnsdist.key \
        -out /etc/ssl/certs/dnsdist.crt -days 365 -nodes \
        -subj "/C=US/ST=State/L=City/O=Organization/CN=localhost"
    
    chmod 600 /etc/ssl/private/dnsdist.key
    chmod 644 /etc/ssl/certs/dnsdist.crt
    
    success "SSL certificates generated"
}

download_root_hints() {
    log "Downloading root hints"
    
    wget -O /var/lib/unbound/root.hints https://www.internic.net/domain/named.cache
    
    if [ $? -eq 0 ]; then
        chown unbound:unbound /var/lib/unbound/root.hints
        success "Root hints downloaded"
    else
        warning "Failed to download root hints"
    fi
}

configure_firewall() {
    log "Configuring firewall"
    
    if [ "$OS" = "debian" ] || [ "$OS" = "ubuntu" ]; then
        ufw --force enable
        ufw allow 22/tcp
        ufw allow 53/tcp
        ufw allow 53/udp
        ufw allow 443/tcp
        ufw allow 853/tcp
        ufw allow 8083/tcp
        ufw allow 9090/tcp
        ufw allow 3000/tcp
    elif [ "$OS" = "redhat" ]; then
        systemctl enable firewalld
        systemctl start firewalld
        firewall-cmd --permanent --add-service=ssh
        firewall-cmd --permanent --add-service=dns
        firewall-cmd --permanent --add-port=443/tcp
        firewall-cmd --permanent --add-port=853/tcp
        firewall-cmd --permanent --add-port=8083/tcp
        firewall-cmd --permanent --add-port=9090/tcp
        firewall-cmd --permanent --add-port=3000/tcp
        firewall-cmd --reload
    fi
    
    success "Firewall configured"
}

configure_fail2ban() {
    log "Configuring fail2ban"
    
    cat > /etc/fail2ban/jail.d/dns.conf << EOF
[dnsdist]
enabled = true
port = 53,443,853
filter = dnsdist
logpath = /var/log/dnsdist.log
maxretry = 10
bantime = 3600
findtime = 600
EOF
    
    cat > /etc/fail2ban/filter.d/dnsdist.conf << EOF
[Definition]
failregex = ^.*\[.*\] <HOST>.*dropped.*$
ignoreregex =
EOF
    
    systemctl enable fail2ban
    systemctl start fail2ban
    
    success "Fail2ban configured"
}

start_services() {
    log "Starting services"
    
    systemctl start unbound
    if systemctl is-active --quiet unbound; then
        success "Unbound started successfully"
    else
        error_exit "Failed to start Unbound"
    fi
    
    systemctl start dnsdist
    if systemctl is-active --quiet dnsdist; then
        success "dnsdist started successfully"
    else
        error_exit "Failed to start dnsdist"
    fi
    
    systemctl start prometheus-exporter
    if systemctl is-active --quiet prometheus-exporter; then
        success "Prometheus exporter started successfully"
    else
        warning "Failed to start Prometheus exporter"
    fi
    
    systemctl start blocklist-update.timer
    
    success "All services started"
}

update_blocklists() {
    log "Running initial blocklist update"
    
    if [ -f "$INSTALL_DIR/scripts/update-blocklists.sh" ]; then
        "$INSTALL_DIR/scripts/update-blocklists.sh"
        success "Initial blocklist update completed"
    else
        warning "Blocklist update script not found"
    fi
}

test_installation() {
    log "Testing installation"
    
    if dig @127.0.0.1 google.com >/dev/null 2>&1; then
        success "DNS resolution test passed"
    else
        warning "DNS resolution test failed"
    fi
    
    if curl -s "http://127.0.0.1:443/dns-query?name=google.com&type=A" >/dev/null 2>&1; then
        success "DoH endpoint test passed"
    else
        warning "DoH endpoint test failed"
    fi
    
    success "Installation tests completed"
}

main() {
    log "Starting DNS Resolver installation"
    
    check_root
    detect_os
    update_system
    install_packages
    create_users
    setup_directories
    install_configs
    install_systemd
    setup_ssl
    download_root_hints
    configure_firewall
    configure_fail2ban
    start_services
    update_blocklists
    test_installation
    
    success "DNS Resolver installation completed successfully!"
    
    echo ""
    echo "Next steps:"
    echo "1. Configure your domain name: $INSTALL_DIR/scripts/configure-domain.sh yourdomain.com"
    echo "2. Set up SSL certificates with Let's Encrypt"
    echo "3. Configure your clients to use this DNS server"
    echo ""
    echo "Service status:"
    systemctl status unbound --no-pager -l
    systemctl status dnsdist --no-pager -l
}

main "$@"
