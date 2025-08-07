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
		path VARCHAR(767) NOT NULL UNIQUE,
		size BIGINT NOT NULL,
		content_type VARCHAR(255),
		status ENUM('uploaded', 'processing', 'completed', 'failed') DEFAULT 'uploaded',
		created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
		updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
		
		INDEX idx_status (status)
	);

	CREATE TABLE IF NOT EXISTS chunks (
		id BIGINT AUTO_INCREMENT PRIMARY KEY,
		file_id BIGINT NOT NULL,
		chunk_index INT NOT NULL,
		vector_id BIGINT,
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
