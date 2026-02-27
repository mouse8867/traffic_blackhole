#!/bin/bash
set -e

# TrafficBlackhole v5.1.3 一键安装/卸载脚本
# 放在仓库根目录：/traffic_blackhole/install.sh
# 自动获取最新版本安装

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

# 定义颜色输出函数
print_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_step() {
    echo -e "\n${YELLOW}========================================${NC}"
    echo -e "${YELLOW} $1${NC}"
    echo -e "${YELLOW}========================================${NC}"
}

# 检查依赖工具
check_dependencies() {
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        print_error "系统缺少 curl 或 wget"
        echo "请先安装:"
        echo "  Debian/Ubuntu/Armbian: sudo apt-get update && sudo apt-get install curl -y"
        echo "  CentOS: sudo yum install curl -y"
        exit 1
    fi
}

# 下载函数（自动选择工具）
download_file() {
    local url=$1
    local output=$2
    
    if command -v curl >/dev/null 2>&1; then
        curl -sSL --connect-timeout 30 -o "$output" "$url"
    else
        wget -q --timeout=30 -O "$output" "$url"
    fi
}

# 使用方法
usage() {
    echo "用法: $0 [install|uninstall]"
    echo "  install   - 安装流量黑洞 (默认)"
    echo "  uninstall - 卸载流量黑洞"
    exit 1
}

ACTION=${1:-install}
INSTALL_DIR="/opt/traffic"

case $ACTION in
    install)
        print_step "TrafficBlackhole v5.1.3 自动化部署脚本"
        
        # 检查依赖
        check_dependencies
        
        # 1. 架构检测
        print_info "检测系统架构..."
        ARCH=$(uname -m)
        if [ "$ARCH" = "x86_64" ]; then
            TARGET_ARCH="amd64"
        elif [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
            TARGET_ARCH="arm64"
        else
            print_error "不支持的架构: $ARCH，仅支持 amd64/arm64"
            exit 1
        fi
        print_info "✅ 识别架构: $ARCH → $TARGET_ARCH"
        
        # 2. 时间同步配置（低功耗设备关键！）
        print_step "配置系统时间同步"
        
        # 设置时区
        timedatectl set-timezone Asia/Shanghai 2>/dev/null || print_warn "设置时区失败，继续执行"
        
        # 配置NTP服务器
        if [ -f /etc/systemd/timesyncd.conf ]; then
            if grep -q "NTP=" /etc/systemd/timesyncd.conf; then
                sudo sed -i 's/^.*NTP=.*/NTP=ntp.aliyun.com ntp.ntsc.ac.cn ntp.tencent.com/g' /etc/systemd/timesyncd.conf
            else
                echo "NTP=ntp.aliyun.com ntp.ntsc.ac.cn ntp.tencent.com" | sudo tee -a /etc/systemd/timesyncd.conf >/dev/null
            fi
            sudo systemctl restart systemd-timesyncd 2>/dev/null || true
            sudo systemctl enable systemd-timesyncd 2>/dev/null || true
            print_info "✅ NTP时间同步服务已配置"
        else
            print_warn "未找到 timesyncd.conf，跳过NTP配置"
        fi
        
        # 3. 获取最新版本号
        print_step "获取最新版本信息"
        
        VERSION_URL="https://gitee.com/Barred_Owlet/traffic_blackhole/raw/master/releases/version.json"
        
        if command -v curl >/dev/null 2>&1; then
            VERSION_JSON=$(curl -s --connect-timeout 10 "$VERSION_URL")
        else
            VERSION_JSON=$(wget -q --timeout=10 -O- "$VERSION_URL")
        fi
        
        if [ -n "$VERSION_JSON" ]; then
            LATEST_VERSION=$(echo "$VERSION_JSON" | grep -o '"version":"[^"]*' | cut -d'"' -f4)
        fi
        
        if [ -z "$LATEST_VERSION" ] || [ "$LATEST_VERSION" = "null" ]; then
            print_warn "获取最新版本失败，使用默认版本 v5.1.3"
            LATEST_VERSION="v5.1.3"
        fi
        print_info "✅ 最新版本: $LATEST_VERSION"
        
        # 4. 创建安装目录
        print_info "创建安装目录: $INSTALL_DIR"
        sudo mkdir -p "$INSTALL_DIR"
        
        # 5. 下载程序文件
        print_step "下载程序文件"
        
        BASE_URL="https://gitee.com/.../releases/download/${LATEST_VERSION}/"
        
        # 下载核心程序
        print_info "下载核心程序 (traffic-core)..."
        CORE_URL="${BASE_URL}/traffic-core_linux_${TARGET_ARCH}"
        if ! download_file "$CORE_URL" "/tmp/traffic-core"; then
            print_error "核心程序下载失败"
            exit 1
        fi
        sudo mv /tmp/traffic-core "$INSTALL_DIR/traffic-core"
        sudo chmod +x "$INSTALL_DIR/traffic-core"
        
        # 下载WebUI程序（两个架构都下载，通过脚本选择）
        print_info "下载WebUI程序 (通用架构)..."
        
        WEBUI_AMD64_URL="${BASE_URL}/traffic-webui_amd64"
        WEBUI_ARM64_URL="${BASE_URL}/traffic-webui_arm64"
        
        if ! download_file "$WEBUI_AMD64_URL" "/tmp/traffic-webui_amd64"; then
            print_error "WebUI amd64版本下载失败"
            exit 1
        fi
        if ! download_file "$WEBUI_ARM64_URL" "/tmp/traffic-webui_arm64"; then
            print_error "WebUI arm64版本下载失败"
            exit 1
        fi
        
        sudo mv /tmp/traffic-webui_amd64 "$INSTALL_DIR/traffic-webui_amd64"
        sudo mv /tmp/traffic-webui_arm64 "$INSTALL_DIR/traffic-webui_arm64"
        sudo chmod +x "$INSTALL_DIR/traffic-webui_amd64" "$INSTALL_DIR/traffic-webui_arm64"
        
        # 创建WebUI启动脚本（自动选择架构）
        cat > /tmp/traffic-webui << 'EOF'
#!/bin/bash
# 自动检测架构并启动对应版本的WebUI

ARCH=$(uname -m)
SCRIPT_DIR=$(dirname "$0")

if [ "$ARCH" = "x86_64" ]; then
    exec "$SCRIPT_DIR/traffic-webui_amd64" "$@"
elif [ "$ARCH" = "aarch64" ] || [ "$ARCH" = "arm64" ]; then
    exec "$SCRIPT_DIR/traffic-webui_arm64" "$@"
else
    echo "不支持的架构: $ARCH"
    exit 1
fi
EOF
        sudo mv /tmp/traffic-webui "$INSTALL_DIR/traffic-webui"
        sudo chmod +x "$INSTALL_DIR/traffic-webui"
        
        # 下载配置文件
        print_info "下载配置文件..."
        CONFIG_URL="${BASE_URL}/config.ini"
        if ! download_file "$CONFIG_URL" "/tmp/config.ini"; then
            print_warn "配置文件下载失败，使用默认配置"
            cat > /tmp/config.ini << 'EOF'
[BASE]
version_compat = v5.1.3
log_keep_days = 3
log_rotate_unit = day

[DOWNLOAD]
max_threads = 4
single_link_timeout = 300
chunk_size = 65536
retry_times = 3
total_max_speed = 0

[TRAFFIC]
daily_traffic_limit = 4500
archive_days = 365

[SCHEDULE]
enable_schedule = true
schedule_start = 00:10
schedule_end = 23:55

[UPGRADE]
links_url = https://gitee.com/Barred_Owlet/traffic_blackhole/raw/master/customlinksupdate/custom_links.json
links_url_backup = https://trafficlinks.pages.dev/custom_links.json
version_url = https://gitee.com/Barred_Owlet/traffic_blackhole/raw/master/releases/version.json
backup_keep_days = 3

[WEBUI]
port = 7777
auth_pwd = ""
EOF
        fi
        sudo mv /tmp/config.ini "$INSTALL_DIR/config.ini"
        
        print_info "✅ 文件部署完成"
        
        # 6. 注册systemd服务
        print_step "注册系统服务"
        
        # 核心服务
        sudo tee /etc/systemd/system/traffic-core.service >/dev/null << EOF
[Unit]
Description=TrafficBlackhole Core ${LATEST_VERSION}
After=network-online.target systemd-timesyncd.service
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
ExecStartPre=/bin/sleep 30
ExecStart=${INSTALL_DIR}/traffic-core
Restart=always
RestartSec=10
TimeoutStopSec=10
StandardOutput=null
StandardError=null
User=root

[Install]
WantedBy=multi-user.target
EOF

        # WebUI服务
        sudo tee /etc/systemd/system/traffic-webui.service >/dev/null << EOF
[Unit]
Description=TrafficBlackhole WebUI ${LATEST_VERSION}
After=traffic-core.service
Requires=traffic-core.service

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
ExecStart=${INSTALL_DIR}/traffic-webui
Restart=always
RestartSec=10
User=root

[Install]
WantedBy=multi-user.target
EOF

        sudo systemctl daemon-reload
        sudo systemctl enable traffic-core traffic-webui
        print_info "✅ 服务注册完成"
        
        # 7. 配置每日定时重启
        print_step "配置每日定时重启"
        
        if ! crontab -l 2>/dev/null | grep -q "/sbin/reboot"; then
            (crontab -l 2>/dev/null; echo "05 00 * * * /sbin/reboot") | crontab -
            print_info "✅ 每日00:05自动重启已配置"
        else
            print_info "⏩ 定时重启已存在，跳过"
        fi
        
        # 8. 启动服务
        print_step "启动服务"
        sudo systemctl restart traffic-core traffic-webui
        
        # 9. 检查状态
        sleep 3
        if systemctl is-active --quiet traffic-core; then
            print_info "✅ 核心服务运行正常"
        else
            print_warn "核心服务启动中，请检查: systemctl status traffic-core"
        fi
        
        if systemctl is-active --quiet traffic-webui; then
            print_info "✅ WebUI服务运行正常"
        else
            print_warn "WebUI服务启动中，请检查: systemctl status traffic-webui"
        fi
        
        # 10. 完成提示
        print_step "部署完成"
        IP_ADDR=$(ip route get 1 2>/dev/null | awk '{print $NF;exit}' || echo "本机IP")
        
        echo -e "${GREEN}========================================${NC}"
        echo -e "${GREEN}🎉 TrafficBlackhole ${LATEST_VERSION} 安装成功！${NC}"
        echo -e "${GREEN}========================================${NC}"
        echo -e "📂 安装目录: ${INSTALL_DIR}"
        echo -e "🌐 WebUI地址: http://${IP_ADDR}:7777"
        echo -e ""
        echo -e "📋 服务管理:"
        echo -e "   状态: systemctl status traffic-core"
        echo -e "   日志: journalctl -u traffic-core -f"
        echo -e "   WebUI日志: journalctl -u traffic-webui -f"
        echo -e ""
        echo -e "🔄 重启服务: systemctl restart traffic-core traffic-webui"
        echo -e "🗑️ 卸载命令: $0 uninstall"
        echo -e "${GREEN}========================================${NC}"
        ;;
    
    uninstall)
        print_step "卸载 TrafficBlackhole"
        
        # 1. 停止服务
        print_info "停止服务..."
        sudo systemctl stop traffic-core traffic-webui 2>/dev/null || true
        sudo systemctl disable traffic-core traffic-webui 2>/dev/null || true
        
        # 2. 删除服务文件
        print_info "删除服务文件..."
        sudo rm -f /etc/systemd/system/traffic-core.service
        sudo rm -f /etc/systemd/system/traffic-webui.service
        
        # 3. 删除程序文件
        print_info "删除程序文件..."
        sudo rm -rf /opt/traffic
        
        # 4. 移除定时重启
        print_info "移除定时重启..."
        crontab -l 2>/dev/null | grep -v "/sbin/reboot" | crontab -
        
        # 5. 重新加载systemd
        sudo systemctl daemon-reload
        
        print_info "✅ 卸载完成"
        ;;
    
    *)
        usage
        ;;
esac