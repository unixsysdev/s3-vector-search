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
