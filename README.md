# S3-Compatible Vector Store

A high-performance S3-compatible API that automatically vectorizes uploaded documents using Ollama embeddings and enables semantic search through Qdrant vector database.

## 🚀 Features

- **S3-Compatible API**: Full compatibility with S3 clients (AWS CLI, SDKs, etc.)
- **Automatic Vectorization**: Uploaded documents are automatically processed and embedded
- **Semantic Search**: Vector-based similarity search across document chunks
- **Multiple File Formats**: Support for TXT, MD (production-ready) + PDF, DOCX (framework ready)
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
