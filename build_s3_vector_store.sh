#!/bin/bash

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
NC='\033[0m' # No Color

echo -e "${PURPLE}🚀 S3 Vector Store - Complete Setup${NC}"
echo -e "${YELLOW}=====================================${NC}"

# Set PATH to include Go
export PATH=/snap/bin:$PATH

# Verify Go installation
if ! command -v go &> /dev/null; then
    echo -e "${RED}❌ Go not found. Please install with: snap install go --classic${NC}"
    exit 1
fi

echo -e "${GREEN}✅ Go found: $(go version)${NC}"
echo ""

# Navigate to workspace
cd /root/Workspace

echo -e "${YELLOW}📁 Setting up project directory...${NC}"
mkdir -p s3-vector-store
cd s3-vector-store

echo -e "${BLUE}Step 1/4: Setting up core project structure...${NC}"
bash /root/Workspace/pstack/setup_s3_vector_store.sh

echo -e "${BLUE}Step 2/4: Creating service layer...${NC}"
bash /root/Workspace/pstack/setup_services.sh

echo -e "${BLUE}Step 3/4: Creating handlers and Docker setup...${NC}"
bash /root/Workspace/pstack/setup_final.sh

echo -e "${BLUE}Step 4/4: Final verification and testing...${NC}"

# Final verification
echo -e "${YELLOW}🔍 Verifying project structure...${NC}"
if [ -f "main.go" ] && [ -f "config.yaml" ] && [ -d "internal" ]; then
    echo -e "${GREEN}✅ Project structure is complete${NC}"
else
    echo -e "${RED}❌ Project structure incomplete${NC}"
    exit 1
fi

# Build test
echo -e "${YELLOW}🔨 Testing build...${NC}"
if go build -o s3-vector-store main.go; then
    echo -e "${GREEN}✅ Build successful${NC}"
else
    echo -e "${RED}❌ Build failed${NC}"
    exit 1
fi

echo -e "${PURPLE}🎉 S3 Vector Store Setup Complete!${NC}"
echo -e "${YELLOW}=====================================${NC}"
echo ""
echo -e "${GREEN}📋 What was created:${NC}"
echo -e "  • Complete Go application with S3-compatible API"
echo -e "  • Automatic document vectorization pipeline"
echo -e "  • Semantic search capabilities"
echo -e "  • Health monitoring and management APIs"
echo -e "  • Docker containerization"
echo -e "  • Comprehensive documentation"
echo ""
echo -e "${GREEN}🚀 To start the application:${NC}"
echo -e "  cd /root/Workspace/s3-vector-store"
echo -e "  ./run.sh                    # Quick start"
echo -e "  make verify                 # Check services"
echo -e "  make run                    # Start server"
echo ""
echo -e "${GREEN}🧪 To test the system:${NC}"
echo -e "  make test-s3                # Test S3 operations"
echo -e "  make test-search            # Test search"
echo -e "  make perf-test              # Performance test"
echo ""
echo -e "${GREEN}📊 Service endpoints:${NC}"
echo -e "  • S3 Vector Store: http://localhost:8080"
echo -e "  • Health Check: http://localhost:8080/health"
echo -e "  • Management API: http://localhost:8080/api/v1/"
echo ""
echo -e "${YELLOW}Ready to process and search documents! 🎯${NC}"
