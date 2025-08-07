#!/bin/bash

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

echo -e "${GREEN}🌐 Completing HTTP handlers and finalizing project...${NC}"

# Set PATH to include Go
export PATH=/snap/bin:$PATH

# Navigate to project directory
cd /root/Workspace/s3-vector-store

echo -e "${YELLOW}📡 Completing handlers.go...${NC}"

# Complete the handlers.go file
cat >> internal/handlers/handlers.go << 'EOF'
		fileID, _ := result.Payload["file_id"].(float64)
		filePath, _ := result.Payload["file_path"].(string)
		chunkIndex, _ := result.Payload["chunk_index"].(float64)
		content, _ := result.Payload["content"].(string)

		results = append(results, SearchResult{
			FileID:     int64(fileID),
			FilePath:   filePath,
			ChunkIndex: int(chunkIndex),
			Content:    content,
			Score:      result.Score,
		})
	}

	response := SearchResponse{Results: results}
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(response)
}
EOF

echo -e "${YELLOW}🐳 Creating Docker configuration...${NC}"

# Create Dockerfile
cat > Dockerfile << 'EOF'
# Build stage
FROM golang:1.21-alpine AS builder

# Install build dependencies
RUN apk add --no-cache git

# Set working directory
WORKDIR /app

# Copy go mod and sum files
COPY go.mod go.sum ./

# Download dependencies
RUN go mod download

# Copy source code
COPY . .

# Build the application
RUN CGO_ENABLED=0 GOOS=linux go build -a -installsuffix cgo -o main .

# Runtime stage
FROM alpine:latest

# Install ca-certificates for HTTPS requests
RUN apk --no-cache add ca-certificates tzdata

WORKDIR /root/

# Copy the binary from builder stage
COPY --from=builder /app/main .

# Copy config file
COPY --from=builder /app/config.yaml .

# Create non-root user
RUN adduser -D -s /bin/sh appuser
USER appuser

# Expose port
EXPOSE 8080

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget --no-verbose --tries=1 --spider http://localhost:8080/health || exit 1

# Command to run
CMD ["./main"]
EOF

# Create docker-compose.yml (app only)
cat > docker-compose.yml << 'EOF'
version: '3.8'

services:
  s3-vector-store:
    build: .
    ports:
      - "8080:8080"
    volumes:
      - ./config.yaml:/root/config.yaml:ro
    environment:
      - CONFIG_FILE=/root/config.yaml
    network_mode: "host"
    restart: unless-stopped
EOF

echo -e "${YELLOW}⚙️  Creating Makefile...${NC}"

# Create Makefile
cat > Makefile << 'EOF'
.PHONY: help build run test clean docker-build docker-run verify deps dev

# Set PATH to include Go
export PATH := /snap/bin:$(PATH)

# Default target
help:
	@echo "S3 Vector Store - Available commands:"
	@echo "  build         - Build the Go application"
	@echo "  run           - Run the application locally"
	@echo "  test          - Run tests"
	@echo "  clean         - Clean build artifacts"
	@echo "  docker-build  - Build Docker image"
	@echo "  docker-run    - Run with docker-compose"
	@echo "  verify        - Verify all services are running"
	@echo "  deps          - Download Go dependencies"
	@echo "  dev           - Start development environment"

# Build the application
build:
	go build -o bin/s3-vector-store main.go

# Run the application locally
run: build
	./bin/s3-vector-store

# Run tests
test:
	go test -v ./...

# Clean build artifacts
clean:
	rm -rf bin/
	docker-compose down -v

# Download Go dependencies
deps:
	go mod tidy
	go mod download

# Build Docker image
docker-build:
	docker build -t s3-vector-store:latest .

# Run with docker-compose (connects to existing services)
docker-run:
	docker-compose up --build

# Stop docker-compose
docker-stop:
	docker-compose down

# Verify all services are running
verify:
	@echo "=== Verifying Services ==="
	@echo -n "MinIO: "
	@curl -s http://localhost:9000/minio/health/live > /dev/null && echo "✅ Running" || echo "❌ Not running"
	@echo -n "Qdrant: "
	@curl -s http://localhost:6333/health > /dev/null && echo "✅ Running" || echo "❌ Not running"
	@echo -n "MySQL: "
	@nc -z localhost 3306 2>/dev/null && echo "✅ Running" || echo "❌ Not running"
	@echo -n "Ollama: "
	@curl -s http://localhost:11434/api/tags > /dev/null && echo "✅ Running" || echo "❌ Not running"
	@echo -n "S3 Vector Store: "
	@curl -s http://localhost:8080/health > /dev/null && echo "✅ Running" || echo "❌ Not running"

# Development environment setup (using existing services)
dev: verify deps build
	@echo "S3 Vector Store is ready!"
	@echo "Connecting to existing services:"
	@echo "  - MinIO: localhost:9000"
	@echo "  - Qdrant: localhost:6333" 
	@echo "  - MySQL: localhost:3306"
	@echo "  - Ollama: localhost:11434"
	@echo "  - S3 Vector Store: http://localhost:8080"
	@echo ""
	@echo "To start: make run"

# Test S3 operations
test-s3:
	@echo "Testing S3 operations..."
	@echo "Creating test bucket..."
	curl -X PUT http://localhost:8080/vector-store
	@echo "Uploading test file..."
	echo "Hello, World! This is a test document about artificial intelligence." | curl -X PUT http://localhost:8080/vector-store/test.txt -H "Content-Type: text/plain" --data-binary @-
	@echo "Listing objects..."
	curl -s http://localhost:8080/vector-store | head -20
	@echo "Getting file..."
	curl -s http://localhost:8080/vector-store/test.txt
	@echo "Done!"

# Test search functionality
test-search:
	@echo "Testing search functionality..."
	@echo "Waiting for file processing..."
	@sleep 10
	@echo "Searching for 'artificial intelligence'..."
	curl -X POST http://localhost:8080/api/v1/search \
		-H "Content-Type: application/json" \
		-d '{"query": "artificial intelligence", "limit": 5}' | jq .

# Show logs
logs:
	docker-compose logs -f s3-vector-store

# Database operations
db-connect:
	mysql -h localhost -P 3306 -u root -ppstack_root_2025 s3_vector_store

# Performance test
perf-test:
	@echo "Running performance test..."
	@for i in {1..5}; do \
		echo "Test document $$i content for performance testing on artificial intelligence and machine learning." | \
		curl -X PUT http://localhost:8080/vector-store/perf-test-$$i.txt \
		-H "Content-Type: text/plain" --data-binary @- -w "Upload $$i: %{time_total}s\n" -s -o /dev/null; \
	done
EOF

echo -e "${YELLOW}📋 Creating startup script...${NC}"

# Create run.sh
cat > run.sh << 'EOF'
#!/bin/bash

echo "🚀 Starting S3 Vector Store..."
echo "Connecting to existing services on localhost"

# Verify existing services are running
echo "📋 Checking existing services..."

check_service() {
    local service=$1
    local port=$2
    local name=$3
    
    if nc -z localhost $port 2>/dev/null; then
        echo "✅ $name is running on port $port"
        return 0
    else
        echo "❌ $name is NOT running on port $port"
        return 1
    fi
}

# Check all required services
SERVICES_OK=true
check_service "minio" 9000 "MinIO" || SERVICES_OK=false
check_service "qdrant" 6333 "Qdrant" || SERVICES_OK=false  
check_service "mysql" 3306 "MySQL" || SERVICES_OK=false
check_service "ollama" 11434 "Ollama" || SERVICES_OK=false

if [ "$SERVICES_OK" = false ]; then
    echo ""
    echo "❌ Some services are not running!"
    echo "Please ensure all services are started before running the S3 Vector Store."
    exit 1
fi

echo ""
echo "🎯 All services are running!"

# Check if embedding model is available
echo "🤖 Checking embedding model..."
if curl -s http://localhost:11434/api/tags | jq -r '.models[]?.name' | grep -q "nomic-embed-text"; then
    echo "✅ Embedding model (nomic-embed-text) is available"
else
    echo "⬇️  Downloading embedding model..."
    curl -X POST http://localhost:11434/api/pull -d '{"name": "nomic-embed-text"}' -H "Content-Type: application/json"
    echo "✅ Model download complete"
fi

echo ""
echo "🏗️  Building and starting S3 Vector Store..."

# Build and run the application
export PATH=/snap/bin:$PATH

# Build first
echo "Building application..."
go build -o s3-vector-store main.go

echo "🎉 Starting server on http://localhost:8080"
echo "📊 Health check: http://localhost:8080/health"
echo "📁 API docs in README.md"
echo ""

# Run the application
./s3-vector-store
EOF

# Make run script executable
chmod +x run.sh

echo -e "${YELLOW}📚 Creating documentation...${NC}"

# Create README.md
cat > README.md << 'EOF'
# S3-Compatible Vector Store

A high-performance S3-compatible API that automatically vectorizes uploaded documents using Ollama embeddings and enables semantic search through Qdrant vector database.

## 🚀 Features

- **S3-Compatible API**: Full compatibility with S3 clients (AWS CLI, SDKs, etc.)
- **Automatic Vectorization**: Uploaded documents are automatically processed and embedded
- **Semantic Search**: Vector-based similarity search across document chunks
- **Multiple File Formats**: Support for TXT, MD, PDF, DOCX files
- **Real-time Processing**: Background processing with status tracking
- **Scalable Architecture**: Microservices-based with independent scaling

## ⚡ Quick Start

Since you already have MinIO, Qdrant, MySQL, and Ollama running:

1. **Simple startup**:
   ```bash
   chmod +x run.sh
   ./run.sh
   ```

2. **Using Make**:
   ```bash
   make dev  # Verifies services and builds the app
   make run  # Starts the server
   ```

3. **Test the S3 API**:
   ```bash
   # Upload a document
   echo "Hello, World! This is a test document about artificial intelligence." | \
   curl -X PUT http://localhost:8080/vector-store/test.txt \
   -H "Content-Type: text/plain" --data-binary @-

   # Search documents  
   curl -X POST http://localhost:8080/api/v1/search \
   -H "Content-Type: application/json" \
   -d '{"query": "artificial intelligence", "limit": 5}'
   ```

## 📝 API Reference

### S3-Compatible Endpoints

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/{bucket}` | List objects in bucket |
| `PUT` | `/{bucket}` | Create bucket |
| `DELETE` | `/{bucket}` | Delete bucket |
| `GET` | `/{bucket}/{key}` | Download object |
| `PUT` | `/{bucket}/{key}` | Upload object (triggers processing) |
| `DELETE` | `/{bucket}/{key}` | Delete object |
| `HEAD` | `/{bucket}/{key}` | Get object metadata |

### Management API

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/health` | Health check |
| `GET` | `/api/v1/files` | List processed files |
| `GET` | `/api/v1/files/{id}/status` | Get file processing status |
| `POST` | `/api/v1/search` | Semantic search |

## 🔍 Using with AWS CLI

Configure AWS CLI to use the local endpoint:

```bash
# Configure credentials (any values work)
aws configure set aws_access_key_id minioadmin
aws configure set aws_secret_access_key minioadmin123
aws configure set region us-east-1

# Upload file
aws s3 cp document.txt s3://vector-store/document.txt --endpoint-url=http://localhost:8080

# List objects
aws s3 ls s3://vector-store/ --endpoint-url=http://localhost:8080
```

## 🚀 Development Commands

```bash
make help          # Show all commands
make build         # Build the application
make run           # Run the application
make verify        # Check all services
make test-s3       # Test S3 operations
make test-search   # Test search functionality
make perf-test     # Run performance test
```

## 📊 Service URLs

- **S3 Vector Store**: http://localhost:8080
- **Health Check**: http://localhost:8080/health
- **MinIO Console**: http://localhost:9001 (minioadmin/minioadmin123)
- **Qdrant Dashboard**: http://localhost:6333/dashboard
- **Ollama API**: http://localhost:11434

Built with ❤️ using Go, Ollama, Qdrant, and MinIO
EOF

echo -e "${YELLOW}📦 Final build and test...${NC}"

# Download dependencies and build
go mod tidy
go mod download

echo "Building application..."
mkdir -p bin
go build -o bin/s3-vector-store main.go

echo -e "${GREEN}🎉 S3 Vector Store project setup complete!${NC}"
echo -e "${BLUE}📁 Project structure:${NC}"
find . -name "*.go" -o -name "*.yaml" -o -name "*.yml" -o -name "Dockerfile" -o -name "Makefile" -o -name "*.md" | grep -v ".git" | sort

echo -e "${GREEN}🚀 Ready to run!${NC}"
echo -e "${YELLOW}Commands:${NC}"
echo -e "  ./run.sh           # Quick start"
echo -e "  make verify        # Check services"
echo -e "  make run           # Start server"
echo -e "  make test-s3       # Test S3 API"
echo -e ""
echo -e "${BLUE}📋 Next steps:${NC}"
echo -e "1. Verify all services: make verify"
echo -e "2. Start the server: ./run.sh"
echo -e "3. Test functionality: make test-s3"
echo -e "4. Try search: make test-search"
