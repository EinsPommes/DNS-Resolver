#!/usr/bin/env python3
"""
Prometheus Exporter for DNS Resolver
Collects metrics from Unbound and dnsdist and exposes them for Prometheus
"""

import os
import sys
import time
import json
import socket
import subprocess
import threading
from http.server import HTTPServer, BaseHTTPRequestHandler
from prometheus_client import Counter, Gauge, Histogram, generate_latest, CONTENT_TYPE_LATEST
import logging

# Configure logging
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# Prometheus metrics
dns_queries_total = Counter('dns_queries_total', 'Total DNS queries', ['type', 'status'])
dns_query_duration = Histogram('dns_query_duration_seconds', 'DNS query duration', ['type'])
dns_cache_hits = Counter('dns_cache_hits_total', 'DNS cache hits')
dns_cache_misses = Counter('dns_cache_misses_total', 'DNS cache misses')
dns_blocked_queries = Counter('dns_blocked_queries_total', 'Blocked DNS queries', ['category'])
dns_connections = Gauge('dns_connections_active', 'Active DNS connections')
dns_memory_usage = Gauge('dns_memory_usage_bytes', 'DNS memory usage')
dns_upstream_health = Gauge('dns_upstream_health', 'Upstream DNS server health', ['server'])

class UnboundStats:
    """Collect statistics from Unbound"""
    
    def __init__(self):
        self.control_socket = '/var/run/unbound/unbound.ctl'
    
    def get_stats(self):
        """Get statistics from Unbound control interface"""
        try:
            # Use unbound-control to get stats
            result = subprocess.run(
                ['unbound-control', 'stats'],
                capture_output=True, text=True, timeout=10
            )
            
            if result.returncode != 0:
                logger.error(f"Failed to get Unbound stats: {result.stderr}")
                return {}
            
            stats = {}
            for line in result.stdout.split('\n'):
                if '=' in line:
                    key, value = line.split('=', 1)
                    stats[key.strip()] = value.strip()
            
            return stats
            
        except Exception as e:
            logger.error(f"Error getting Unbound stats: {e}")
            return {}
    
    def update_metrics(self):
        """Update Prometheus metrics with Unbound data"""
        stats = self.get_stats()
        
        if not stats:
            return
        
        # Update query counters
        if 'total.num.queries' in stats:
            dns_queries_total.labels(type='total', status='success')._value._value = int(stats['total.num.queries'])
        
        if 'total.num.cachehits' in stats:
            dns_cache_hits._value._value = int(stats['total.num.cachehits'])
        
        if 'total.num.cachemiss' in stats:
            dns_cache_misses._value._value = int(stats['total.num.cachemiss'])
        
        # Update memory usage
        if 'mem.cache.rrset' in stats and 'mem.cache.message' in stats:
            total_memory = int(stats['mem.cache.rrset']) + int(stats['mem.cache.message'])
            dns_memory_usage.set(total_memory)

class DnsdistStats:
    """Collect statistics from dnsdist"""
    
    def __init__(self):
        self.control_socket = '127.0.0.1:5199'
    
    def get_stats(self):
        """Get statistics from dnsdist control interface"""
        try:
            # Connect to dnsdist control socket
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.settimeout(5)
            sock.connect(('127.0.0.1', 5199))
            
            # Send stats command
            sock.send(b'stats\n')
            
            # Receive response
            response = sock.recv(4096).decode('utf-8')
            sock.close()
            
            stats = {}
            for line in response.split('\n'):
                if '=' in line:
                    key, value = line.split('=', 1)
                    stats[key.strip()] = value.strip()
            
            return stats
            
        except Exception as e:
            logger.error(f"Error getting dnsdist stats: {e}")
            return {}
    
    def update_metrics(self):
        """Update Prometheus metrics with dnsdist data"""
        stats = self.get_stats()
        
        if not stats:
            return
        
        # Update connection count
        if 'frontend-udp-queries' in stats:
            dns_connections.set(int(stats['frontend-udp-queries']))

class MetricsHandler(BaseHTTPRequestHandler):
    """HTTP handler for Prometheus metrics endpoint"""
    
    def do_GET(self):
        if self.path == '/metrics':
            self.send_response(200)
            self.send_header('Content-Type', CONTENT_TYPE_LATEST)
            self.end_headers()
            self.wfile.write(generate_latest())
        elif self.path == '/health':
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            health_data = {
                'status': 'healthy',
                'timestamp': time.time(),
                'services': {
                    'unbound': self.check_service('unbound'),
                    'dnsdist': self.check_service('dnsdist')
                }
            }
            self.wfile.write(json.dumps(health_data).encode())
        else:
            self.send_response(404)
            self.end_headers()
    
    def check_service(self, service_name):
        """Check if a service is running"""
        try:
            result = subprocess.run(
                ['systemctl', 'is-active', service_name],
                capture_output=True, text=True, timeout=5
            )
            return result.stdout.strip() == 'active'
        except:
            return False
    
    def log_message(self, format, *args):
        """Suppress default logging"""
        pass

class MetricsCollector:
    """Main metrics collector"""
    
    def __init__(self):
        self.unbound_stats = UnboundStats()
        self.dnsdist_stats = DnsdistStats()
        self.running = True
    
    def collect_metrics(self):
        """Collect metrics from all sources"""
        while self.running:
            try:
                self.unbound_stats.update_metrics()
                self.dnsdist_stats.update_metrics()
                time.sleep(30)  # Collect every 30 seconds
            except Exception as e:
                logger.error(f"Error collecting metrics: {e}")
                time.sleep(60)  # Wait longer on error
    
    def start_collection(self):
        """Start metrics collection in background thread"""
        thread = threading.Thread(target=self.collect_metrics, daemon=True)
        thread.start()
        return thread

def main():
    """Main entry point"""
    if len(sys.argv) > 1 and sys.argv[1] == '--help':
        print("DNS Resolver Prometheus Exporter")
        print("Usage: python3 prometheus-exporter.py [port]")
        print("Default port: 9090")
        sys.exit(0)
    
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 9090
    
    # Create metrics collector
    collector = MetricsCollector()
    collector.start_collection()
    
    # Start HTTP server
    server_address = ('', port)
    httpd = HTTPServer(server_address, MetricsHandler)
    
    logger.info(f"Starting Prometheus exporter on port {port}")
    logger.info(f"Metrics available at: http://localhost:{port}/metrics")
    logger.info(f"Health check available at: http://localhost:{port}/health")
    
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        logger.info("Shutting down exporter")
        collector.running = False
        httpd.shutdown()

if __name__ == '__main__':
    main()
