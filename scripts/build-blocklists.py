#!/usr/bin/env python3

import os
import sys
import requests
import tempfile
import hashlib
import time
from pathlib import Path
from urllib.parse import urlparse
import logging

logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s',
    handlers=[
        logging.FileHandler('/var/log/blocklist-update.log'),
        logging.StreamHandler()
    ]
)
logger = logging.getLogger(__name__)

class BlocklistManager:
    def __init__(self):
        self.base_dir = Path('/etc/unbound/blocklists')
        self.temp_dir = Path('/tmp/blocklists')
        self.cache_dir = Path('/var/cache/blocklists')
        
        self.base_dir.mkdir(parents=True, exist_ok=True)
        self.temp_dir.mkdir(parents=True, exist_ok=True)
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        
        self.blocklist_sources = {
            'ads': [
                'https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/MobileFilter/sections/adservers.txt',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/BaseFilter/sections/adservers.txt',
                'https://pgl.yoyo.org/adservers/serverlist.php?hostformat=hosts&showintro=0&mimetype=plaintext'
            ],
            'malware': [
                'https://raw.githubusercontent.com/StevenBlack/hosts/master/data/urlhaus/hosts',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/MalwareFilter/sections/malware.txt',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/SpywareFilter/sections/spyware.txt'
            ],
            'tracking': [
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/SpywareFilter/sections/tracking.txt',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/BaseFilter/sections/tracking.txt'
            ],
            'adult': [
                'https://raw.githubusercontent.com/StevenBlack/hosts/master/data/UncheckyAds/hosts',
                'https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/AdultFilter/sections/adult.txt'
            ]
        }
        
        self.block_ips = {
            'default': '0.0.0.0',
            'ipv6': '::'
        }

    def download_file(self, url, timeout=30):
        try:
            url_hash = hashlib.md5(url.encode()).hexdigest()
            cache_file = self.cache_dir / f"{url_hash}.cache"
            
            # use cache if less than 1 hour old
            if cache_file.exists():
                cache_time = cache_file.stat().st_mtime
                if time.time() - cache_time < 3600:
                    logger.info(f"Using cached version of {url}")
                    return cache_file.read_text(encoding='utf-8', errors='ignore')
            
            logger.info(f"Downloading {url}")
            headers = {'User-Agent': 'DNS-Resolver-Blocklist-Updater/1.0'}
            
            response = requests.get(url, headers=headers, timeout=timeout)
            response.raise_for_status()
            
            cache_file.write_text(response.text, encoding='utf-8')
            return response.text
            
        except requests.RequestException as e:
            logger.error(f"Failed to download {url}: {e}")
            return None
        except Exception as e:
            logger.error(f"Unexpected error downloading {url}: {e}")
            return None

    def parse_hosts_file(self, content):
        domains = set()
        
        for line in content.split('\n'):
            line = line.strip()
            
            if not line or line.startswith('#'):
                continue
            
            parts = line.split()
            if len(parts) >= 2:
                for domain in parts[1:]:
                    domain = domain.strip()
                    if domain and '.' in domain:
                        domains.add(domain.lower())
        
        return domains

    def parse_adblock_list(self, content):
        domains = set()
        
        for line in content.split('\n'):
            line = line.strip()
            
            if not line or line.startswith('!'):
                continue
            
            if line.startswith('||') and line.endswith('^'):
                domain = line[2:-1]
                if '.' in domain:
                    domains.add(domain.lower())
            elif line.startswith('||') and '^' in line:
                domain = line[2:line.index('^')]
                if '.' in domain:
                    domains.add(domain.lower())
            elif not line.startswith('|') and not line.startswith('@') and '.' in line:
                if '^' in line:
                    domain = line[:line.index('^')]
                else:
                    domain = line
                if '.' in domain and not any(char in domain for char in ['*', '?', '[', ']']):
                    domains.add(domain.lower())
        
        return domains

    def process_blocklist(self, category, urls):
        all_domains = set()
        
        for url in urls:
            content = self.download_file(url)
            if not content:
                continue
            
            if 'hosts' in url.lower() or content.count('\t') > 0:
                domains = self.parse_hosts_file(content)
            else:
                domains = self.parse_adblock_list(content)
            
            logger.info(f"Extracted {len(domains)} domains from {url}")
            all_domains.update(domains)
        
        return all_domains

    def generate_unbound_config(self, domains, category):
        config_lines = [
            f"# {category.title()} blocklist - Generated on {time.strftime('%Y-%m-%d %H:%M:%S')}",
            f"# Total domains: {len(domains)}",
            ""
        ]
        
        sorted_domains = sorted(domains)
        
        for domain in sorted_domains:
            config_lines.append(f'local-zone: "{domain}" redirect')
            config_lines.append(f'local-data: "{domain} A {self.block_ips["default"]}"')
            config_lines.append(f'local-data: "{domain} AAAA {self.block_ips["ipv6"]}"')
            config_lines.append("")
        
        return '\n'.join(config_lines)

    def update_blocklists(self):
        logger.info("Starting blocklist update")
        
        for category, urls in self.blocklist_sources.items():
            logger.info(f"Processing {category} blocklists")
            
            domains = self.process_blocklist(category, urls)
            
            if domains:
                config_content = self.generate_unbound_config(domains, category)
                config_file = self.base_dir / f"{category}.conf"
                config_file.write_text(config_content)
                logger.info(f"Generated {config_file} with {len(domains)} domains")
            else:
                logger.warning(f"No domains found for {category}")
        
        self.generate_combined_blocklist()
        logger.info("Blocklist update completed")

    def generate_combined_blocklist(self):
        all_domains = set()
        
        for config_file in self.base_dir.glob("*.conf"):
            if config_file.name == "combined.conf":
                continue
                
            content = config_file.read_text()
            for line in content.split('\n'):
                if line.startswith('local-zone: "') and line.endswith('" redirect'):
                    domain = line[13:-9]
                    all_domains.add(domain)
        
        if all_domains:
            config_content = self.generate_unbound_config(all_domains, "combined")
            combined_file = self.base_dir / "combined.conf"
            combined_file.write_text(config_content)
            logger.info(f"Generated combined blocklist with {len(all_domains)} domains")

    def reload_unbound(self):
        try:
            import subprocess
            result = subprocess.run(['unbound-control', 'reload'], 
                                  capture_output=True, text=True, timeout=30)
            if result.returncode == 0:
                logger.info("Unbound configuration reloaded successfully")
            else:
                logger.error(f"Failed to reload Unbound: {result.stderr}")
        except Exception as e:
            logger.error(f"Error reloading Unbound: {e}")

def main():
    if os.geteuid() != 0:
        logger.error("This script must be run as root")
        sys.exit(1)
    
    manager = BlocklistManager()
    
    try:
        manager.update_blocklists()
        manager.reload_unbound()
        logger.info("Blocklist update completed successfully")
    except Exception as e:
        logger.error(f"Blocklist update failed: {e}")
        sys.exit(1)

if __name__ == "__main__":
    main()
