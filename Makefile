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
