#!/bin/bash

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}🚀 Setting up S3 Vector Store Project${NC}"

# Set PATH to include Go
export PATH=/snap/bin:$PATH

# Verify Go is available
if ! command -v go &> /dev/null; then
    echo -e "${RED}❌ Go not found in PATH${NC}"
    exit 1
fi

echo -e "${GREEN}✅ Go found: $(go version)${NC}"

# Navigate to project directory
cd /root/Workspace/s3-vector-store

echo -e "${YELLOW}📁 Creating project structure...${NC}"

# Create directories
mkdir -p internal/config internal/handlers internal/services

# Create go.mod
cat > go.mod << 'EOF'
module s3-vector-store

go 1.21

require (
	github.com/gorilla/mux v1.8.1
	github.com/minio/minio-go/v7 v7.0.66
	github.com/go-sql-driver/mysql v1.7.1
	github.com/joho/godotenv v1.4.0
	github.com/sirupsen/logrus v1.9.3
	gopkg.in/yaml.v2 v2.4.0
)
EOF

# Create config.yaml
cat > config.yaml << 'EOF'
server:
  port: 8080
  host: "0.0.0.0"

minio:
  endpoint: "localhost:9000"
  access_key: "minioadmin"
  secret_key: "minioadmin123"
  use_ssl: false
  bucket: "vector-store"

qdrant:
  url: "http://localhost:6333"
  collection_name: "document_chunks"
  vector_size: 768

mysql:
  host: "localhost"
  port: 3306
  username: "root"
  password: "pstack_root_2025"
  database: "s3_vector_store"

ollama:
  endpoint: "http://localhost:11434"
  model: "nomic-embed-text"
  timeout: "30s"

processing:
  chunk_size: 512
  chunk_overlap: 50
  max_file_size: "100MB"
  supported_types:
    - ".txt"
    - ".md"
    - ".pdf"
    - ".docx"

logging:
  level: "info"
  format: "json"
EOF

# Create main.go
cat > main.go << 'EOF'
package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/gorilla/mux"
	"github.com/sirupsen/logrus"

	"s3-vector-store/internal/config"
	"s3-vector-store/internal/handlers"
	"s3-vector-store/internal/services"
)

func main() {
	// Load configuration
	cfg, err := config.Load("config.yaml")
	if err != nil {
		log.Fatalf("Failed to load config: %v", err)
	}

	// Setup logging
	setupLogging(cfg.Logging.Level, cfg.Logging.Format)
	
	logger := logrus.WithField("service", "s3-vector-store")
	logger.Info("Starting S3 Vector Store server")

	// Initialize services
	services, err := services.NewServices(cfg)
	if err != nil {
		logger.Fatalf("Failed to initialize services: %v", err)
	}
	defer services.Close()

	// Setup HTTP handlers
	handler := handlers.NewHandler(services, logger)
	
	// Create router
	router := mux.NewRouter()
	
	// Health check endpoint
	router.HandleFunc("/health", handler.HealthCheck).Methods("GET")
	
	// S3 API endpoints
	s3Router := router.PathPrefix("/").Subrouter()
	
	// Bucket operations
	s3Router.HandleFunc("/{bucket}", handler.ListObjects).Methods("GET")
	s3Router.HandleFunc("/{bucket}", handler.CreateBucket).Methods("PUT")
	s3Router.HandleFunc("/{bucket}", handler.DeleteBucket).Methods("DELETE")
	
	// Object operations
	s3Router.HandleFunc("/{bucket}/{key:.*}", handler.GetObject).Methods("GET")
	s3Router.HandleFunc("/{bucket}/{key:.*}", handler.PutObject).Methods("PUT")
	s3Router.HandleFunc("/{bucket}/{key:.*}", handler.DeleteObject).Methods("DELETE")
	s3Router.HandleFunc("/{bucket}/{key:.*}", handler.HeadObject).Methods("HEAD")

	// Management API endpoints
	apiRouter := router.PathPrefix("/api/v1").Subrouter()
	apiRouter.HandleFunc("/files", handler.ListFiles).Methods("GET")
	apiRouter.HandleFunc("/files/{id}/status", handler.GetFileStatus).Methods("GET")
	apiRouter.HandleFunc("/search", handler.SearchDocuments).Methods("POST")

	// Create HTTP server
	server := &http.Server{
		Addr:         fmt.Sprintf("%s:%d", cfg.Server.Host, cfg.Server.Port),
		Handler:      router,
		ReadTimeout:  15 * time.Second,
		WriteTimeout: 15 * time.Second,
		IdleTimeout:  60 * time.Second,
	}

	// Start server in a goroutine
	go func() {
		logger.Infof("Server starting on %s", server.Addr)
		if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			logger.Fatalf("Server failed to start: %v", err)
		}
	}()

	// Wait for interrupt signal to gracefully shutdown
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit

	logger.Info("Shutting down server...")

	// Graceful shutdown
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	if err := server.Shutdown(ctx); err != nil {
		logger.Errorf("Server forced to shutdown: %v", err)
	}

	logger.Info("Server stopped")
}

func setupLogging(level, format string) {
	// Set log level
	switch level {
	case "debug":
		logrus.SetLevel(logrus.DebugLevel)
	case "info":
		logrus.SetLevel(logrus.InfoLevel)
	case "warn":
		logrus.SetLevel(logrus.WarnLevel)
	case "error":
		logrus.SetLevel(logrus.ErrorLevel)
	default:
		logrus.SetLevel(logrus.InfoLevel)
	}

	// Set log format
	if format == "json" {
		logrus.SetFormatter(&logrus.JSONFormatter{})
	} else {
		logrus.SetFormatter(&logrus.TextFormatter{
			FullTimestamp: true,
		})
	}
}
EOF

echo -e "${YELLOW}📝 Creating config management...${NC}"

# Create internal/config/config.go
cat > internal/config/config.go << 'EOF'
package config

import (
	"fmt"
	"io/ioutil"
	"time"

	"gopkg.in/yaml.v2"
)

type Config struct {
	Server     ServerConfig     `yaml:"server"`
	MinIO      MinIOConfig      `yaml:"minio"`
	Qdrant     QdrantConfig     `yaml:"qdrant"`
	MySQL      MySQLConfig      `yaml:"mysql"`
	Ollama     OllamaConfig     `yaml:"ollama"`
	Processing ProcessingConfig `yaml:"processing"`
	Logging    LoggingConfig    `yaml:"logging"`
}

type ServerConfig struct {
	Port int    `yaml:"port"`
	Host string `yaml:"host"`
}

type MinIOConfig struct {
	Endpoint  string `yaml:"endpoint"`
	AccessKey string `yaml:"access_key"`
	SecretKey string `yaml:"secret_key"`
	UseSSL    bool   `yaml:"use_ssl"`
	Bucket    string `yaml:"bucket"`
}

type QdrantConfig struct {
	URL            string `yaml:"url"`
	CollectionName string `yaml:"collection_name"`
	VectorSize     int    `yaml:"vector_size"`
}

type MySQLConfig struct {
	Host     string `yaml:"host"`
	Port     int    `yaml:"port"`
	Username string `yaml:"username"`
	Password string `yaml:"password"`
	Database string `yaml:"database"`
}

type OllamaConfig struct {
	Endpoint string        `yaml:"endpoint"`
	Model    string        `yaml:"model"`
	Timeout  time.Duration `yaml:"timeout"`
}

type ProcessingConfig struct {
	ChunkSize      int      `yaml:"chunk_size"`
	ChunkOverlap   int      `yaml:"chunk_overlap"`
	MaxFileSize    string   `yaml:"max_file_size"`
	SupportedTypes []string `yaml:"supported_types"`
}

type LoggingConfig struct {
	Level  string `yaml:"level"`
	Format string `yaml:"format"`
}

func Load(filename string) (*Config, error) {
	data, err := ioutil.ReadFile(filename)
	if err != nil {
		return nil, err
	}

	var config Config
	if err := yaml.Unmarshal(data, &config); err != nil {
		return nil, err
	}

	return &config, nil
}

// GetDSN returns MySQL Data Source Name
func (c *MySQLConfig) GetDSN() string {
	return fmt.Sprintf("%s:%s@tcp(%s:%d)/%s?parseTime=true&multiStatements=true",
		c.Username, c.Password, c.Host, c.Port, c.Database)
}
EOF

echo -e "${YELLOW}🔧 Creating services layer...${NC}"

# Create internal/services/services.go
cat > internal/services/services.go << 'EOF'
package services

import (
	"context"
	"database/sql"
	"fmt"

	_ "github.com/go-sql-driver/mysql"
	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"

	"s3-vector-store/internal/config"
)

type Services struct {
	Config      *config.Config
	MinIO       *minio.Client
	MySQL       *sql.DB
	Qdrant      *QdrantClient
	Ollama      *OllamaClient
	Processor   *ProcessingService
}

func NewServices(cfg *config.Config) (*Services, error) {
	services := &Services{Config: cfg}

	// Initialize MinIO client
	minioClient, err := minio.New(cfg.MinIO.Endpoint, &minio.Options{
		Creds:  credentials.NewStaticV4(cfg.MinIO.AccessKey, cfg.MinIO.SecretKey, ""),
		Secure: cfg.MinIO.UseSSL,
	})
	if err != nil {
		return nil, fmt.Errorf("failed to create MinIO client: %w", err)
	}
	services.MinIO = minioClient

	// Initialize MySQL connection
	db, err := sql.Open("mysql", cfg.MySQL.GetDSN())
	if err != nil {
		return nil, fmt.Errorf("failed to connect to MySQL: %w", err)
	}
	
	if err := db.Ping(); err != nil {
		return nil, fmt.Errorf("failed to ping MySQL: %w", err)
	}
	services.MySQL = db

	// Initialize Qdrant client
	qdrantClient := NewQdrantClient(cfg.Qdrant.URL, cfg.Qdrant.CollectionName)
	services.Qdrant = qdrantClient

	// Initialize Ollama client
	ollamaClient := NewOllamaClient(cfg.Ollama.Endpoint, cfg.Ollama.Model, cfg.Ollama.Timeout)
	services.Ollama = ollamaClient

	// Initialize processing service
	processingService := NewProcessingService(services)
	services.Processor = processingService

	// Setup database schema
	if err := services.setupDatabase(); err != nil {
		return nil, fmt.Errorf("failed to setup database: %w", err)
	}

	// Ensure MinIO bucket exists
	if err := services.ensureBucket(); err != nil {
		return nil, fmt.Errorf("failed to ensure bucket: %w", err)
	}

	// Setup Qdrant collection
	if err := services.setupQdrantCollection(); err != nil {
		return nil, fmt.Errorf("failed to setup Qdrant collection: %w", err)
	}

	return services, nil
}

func (s *Services) Close() error {
	if s.MySQL != nil {
		s.MySQL.Close()
	}
	return nil
}

func (s *Services) setupDatabase() error {
	schema := `
	CREATE DATABASE IF NOT EXISTS s3_vector_store;
	USE s3_vector_store;

	CREATE TABLE IF NOT EXISTS files (
		id BIGINT AUTO_INCREMENT PRIMARY KEY,
		path VARCHAR(1024) NOT NULL UNIQUE,
		size BIGINT NOT NULL,
		content_type VARCHAR(255),
		status ENUM('uploaded', 'processing', 'completed', 'failed') DEFAULT 'uploaded',
		created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
		updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
		INDEX idx_path (path(255)),
		INDEX idx_status (status)
	);

	CREATE TABLE IF NOT EXISTS chunks (
		id BIGINT AUTO_INCREMENT PRIMARY KEY,
		file_id BIGINT NOT NULL,
		chunk_index INT NOT NULL,
		vector_id VARCHAR(255),
		content_preview TEXT,
		created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
		FOREIGN KEY (file_id) REFERENCES files(id) ON DELETE CASCADE,
		UNIQUE KEY unique_file_chunk (file_id, chunk_index),
		INDEX idx_vector_id (vector_id)
	);

	CREATE TABLE IF NOT EXISTS processing_jobs (
		id BIGINT AUTO_INCREMENT PRIMARY KEY,
		file_id BIGINT NOT NULL,
		status ENUM('pending', 'processing', 'completed', 'failed') DEFAULT 'pending',
		error_message TEXT,
		attempts INT DEFAULT 0,
		created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
		updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
		FOREIGN KEY (file_id) REFERENCES files(id) ON DELETE CASCADE,
		INDEX idx_status (status)
	);
	`

	_, err := s.MySQL.Exec(schema)
	return err
}

func (s *Services) ensureBucket() error {
	ctx := context.Background()
	
	exists, err := s.MinIO.BucketExists(ctx, s.Config.MinIO.Bucket)
	if err != nil {
		return err
	}

	if !exists {
		return s.MinIO.MakeBucket(ctx, s.Config.MinIO.Bucket, minio.MakeBucketOptions{})
	}

	return nil
}

func (s *Services) setupQdrantCollection() error {
	// First, check if we can get embedding dimension from Ollama
	testEmbedding, err := s.Ollama.GetEmbedding("test")
	if err != nil {
		return fmt.Errorf("failed to get test embedding: %w", err)
	}

	vectorSize := len(testEmbedding)
	s.Config.Qdrant.VectorSize = vectorSize

	return s.Qdrant.EnsureCollection(s.Config.Qdrant.CollectionName, vectorSize)
}
EOF

echo -e "${GREEN}✅ Core project files created!${NC}"
echo -e "${YELLOW}📦 Downloading dependencies...${NC}"

# Download dependencies
go mod tidy

echo -e "${GREEN}🎉 S3 Vector Store project setup complete!${NC}"
echo -e "${YELLOW}📁 Project structure:${NC}"
find . -type f -name "*.go" -o -name "*.yaml" -o -name "go.mod" | sort

echo -e "${GREEN}🚀 To continue setup:${NC}"
echo -e "1. Run the remaining setup script to create all service files"
echo -e "2. Verify your services are running (MinIO, Qdrant, MySQL, Ollama)"
echo -e "3. Build and run: ${YELLOW}go build && ./s3-vector-store${NC}"
