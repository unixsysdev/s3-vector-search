#!/bin/bash

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}🔧 Creating remaining service files...${NC}"

# Set PATH to include Go
export PATH=/snap/bin:$PATH

# Navigate to project directory
cd /root/Workspace/s3-vector-store

echo -e "${YELLOW}🤖 Creating Ollama client...${NC}"

# Create internal/services/ollama.go
cat > internal/services/ollama.go << 'EOF'
package services

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"time"
)

type OllamaClient struct {
	endpoint string
	model    string
	timeout  time.Duration
	client   *http.Client
}

type EmbeddingRequest struct {
	Model  string `json:"model"`
	Prompt string `json:"prompt"`
}

type EmbeddingResponse struct {
	Embedding []float32 `json:"embedding"`
}

type ModelsResponse struct {
	Models []ModelInfo `json:"models"`
}

type ModelInfo struct {
	Name string `json:"name"`
	Size int64  `json:"size"`
}

func NewOllamaClient(endpoint, model string, timeout time.Duration) *OllamaClient {
	return &OllamaClient{
		endpoint: endpoint,
		model:    model,
		timeout:  timeout,
		client: &http.Client{
			Timeout: timeout,
		},
	}
}

func (c *OllamaClient) GetEmbedding(text string) ([]float32, error) {
	ctx, cancel := context.WithTimeout(context.Background(), c.timeout)
	defer cancel()

	req := EmbeddingRequest{
		Model:  c.model,
		Prompt: text,
	}

	jsonData, err := json.Marshal(req)
	if err != nil {
		return nil, fmt.Errorf("failed to marshal request: %w", err)
	}

	httpReq, err := http.NewRequestWithContext(ctx, "POST", c.endpoint+"/api/embeddings", bytes.NewBuffer(jsonData))
	if err != nil {
		return nil, fmt.Errorf("failed to create request: %w", err)
	}

	httpReq.Header.Set("Content-Type", "application/json")

	resp, err := c.client.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("failed to send request: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return nil, fmt.Errorf("ollama API error %d: %s", resp.StatusCode, string(body))
	}

	var embeddingResp EmbeddingResponse
	if err := json.NewDecoder(resp.Body).Decode(&embeddingResp); err != nil {
		return nil, fmt.Errorf("failed to decode response: %w", err)
	}

	return embeddingResp.Embedding, nil
}

func (c *OllamaClient) ListModels() ([]ModelInfo, error) {
	ctx, cancel := context.WithTimeout(context.Background(), c.timeout)
	defer cancel()

	httpReq, err := http.NewRequestWithContext(ctx, "GET", c.endpoint+"/api/tags", nil)
	if err != nil {
		return nil, fmt.Errorf("failed to create request: %w", err)
	}

	resp, err := c.client.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("failed to send request: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("ollama API error: %d", resp.StatusCode)
	}

	var modelsResp ModelsResponse
	if err := json.NewDecoder(resp.Body).Decode(&modelsResp); err != nil {
		return nil, fmt.Errorf("failed to decode response: %w", err)
	}

	return modelsResp.Models, nil
}

func (c *OllamaClient) HealthCheck() error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	httpReq, err := http.NewRequestWithContext(ctx, "GET", c.endpoint+"/api/tags", nil)
	if err != nil {
		return err
	}

	resp, err := c.client.Do(httpReq)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("ollama not healthy: %d", resp.StatusCode)
	}

	return nil
}
EOF

echo -e "${YELLOW}🔍 Creating Qdrant client...${NC}"

# Create internal/services/qdrant.go
cat > internal/services/qdrant.go << 'EOF'
package services

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"time"
)

type QdrantClient struct {
	baseURL        string
	collectionName string
	client         *http.Client
}

type CreateCollectionRequest struct {
	Vectors VectorConfig `json:"vectors"`
}

type VectorConfig struct {
	Size     int    `json:"size"`
	Distance string `json:"distance"`
}

type UpsertRequest struct {
	Points []Point `json:"points"`
}

type Point struct {
	ID      string                 `json:"id"`
	Vector  []float32              `json:"vector"`
	Payload map[string]interface{} `json:"payload"`
}

type SearchRequest struct {
	Vector      []float32              `json:"vector"`
	Limit       int                    `json:"limit"`
	WithPayload bool                   `json:"with_payload"`
	Params      map[string]interface{} `json:"params,omitempty"`
}

type SearchResponse struct {
	Result []SearchResult `json:"result"`
}

type SearchResult struct {
	ID      string                 `json:"id"`
	Score   float64                `json:"score"`
	Payload map[string]interface{} `json:"payload"`
}

func NewQdrantClient(baseURL, collectionName string) *QdrantClient {
	return &QdrantClient{
		baseURL:        baseURL,
		collectionName: collectionName,
		client: &http.Client{
			Timeout: 30 * time.Second,
		},
	}
}

func (c *QdrantClient) EnsureCollection(collectionName string, vectorSize int) error {
	// Check if collection exists
	resp, err := c.client.Get(fmt.Sprintf("%s/collections/%s", c.baseURL, collectionName))
	if err != nil {
		return fmt.Errorf("failed to check collection: %w", err)
	}
	resp.Body.Close()

	if resp.StatusCode == http.StatusOK {
		return nil // Collection already exists
	}

	// Create collection
	createReq := CreateCollectionRequest{
		Vectors: VectorConfig{
			Size:     vectorSize,
			Distance: "cosine",
		},
	}

	jsonData, err := json.Marshal(createReq)
	if err != nil {
		return fmt.Errorf("failed to marshal create request: %w", err)
	}

	url := fmt.Sprintf("%s/collections/%s", c.baseURL, collectionName)
	req, err := http.NewRequest("PUT", url, bytes.NewBuffer(jsonData))
	if err != nil {
		return fmt.Errorf("failed to create PUT request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err = c.client.Do(req)
	if err != nil {
		return fmt.Errorf("failed to create collection: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("failed to create collection: %d %s", resp.StatusCode, string(body))
	}

	return nil
}

func (c *QdrantClient) UpsertPoints(points []Point) error {
	upsertReq := UpsertRequest{Points: points}

	jsonData, err := json.Marshal(upsertReq)
	if err != nil {
		return fmt.Errorf("failed to marshal upsert request: %w", err)
	}

	url := fmt.Sprintf("%s/collections/%s/points", c.baseURL, c.collectionName)
	req, err := http.NewRequest("PUT", url, bytes.NewBuffer(jsonData))
	if err != nil {
		return fmt.Errorf("failed to create PUT request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := c.client.Do(req)
	if err != nil {
		return fmt.Errorf("failed to upsert points: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("failed to upsert points: %d %s", resp.StatusCode, string(body))
	}

	return nil
}

func (c *QdrantClient) Search(vector []float32, limit int) ([]SearchResult, error) {
	searchReq := SearchRequest{
		Vector:      vector,
		Limit:       limit,
		WithPayload: true,
	}

	jsonData, err := json.Marshal(searchReq)
	if err != nil {
		return nil, fmt.Errorf("failed to marshal search request: %w", err)
	}

	url := fmt.Sprintf("%s/collections/%s/points/search", c.baseURL, c.collectionName)
	resp, err := c.client.Post(url, "application/json", bytes.NewBuffer(jsonData))
	if err != nil {
		return nil, fmt.Errorf("failed to search: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return nil, fmt.Errorf("search failed: %d %s", resp.StatusCode, string(body))
	}

	var searchResp SearchResponse
	if err := json.NewDecoder(resp.Body).Decode(&searchResp); err != nil {
		return nil, fmt.Errorf("failed to decode search response: %w", err)
	}

	return searchResp.Result, nil
}

func (c *QdrantClient) DeletePoints(ids []string) error {
	deleteReq := map[string]interface{}{
		"points": ids,
	}

	jsonData, err := json.Marshal(deleteReq)
	if err != nil {
		return fmt.Errorf("failed to marshal delete request: %w", err)
	}

	url := fmt.Sprintf("%s/collections/%s/points/delete", c.baseURL, c.collectionName)
	req, err := http.NewRequest("POST", url, bytes.NewBuffer(jsonData))
	if err != nil {
		return fmt.Errorf("failed to create delete request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")

	resp, err := c.client.Do(req)
	if err != nil {
		return fmt.Errorf("failed to delete points: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("failed to delete points: %d %s", resp.StatusCode, string(body))
	}

	return nil
}

func (c *QdrantClient) HealthCheck() error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	req, err := http.NewRequestWithContext(ctx, "GET", c.baseURL+"/health", nil)
	if err != nil {
		return err
	}

	resp, err := c.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("qdrant not healthy: %d", resp.StatusCode)
	}

	return nil
}
EOF

echo -e "${YELLOW}⚙️  Creating processing service...${NC}"

# Create processing service - split into two parts due to length
cat > internal/services/processing.go << 'EOF'
package services

import (
	"context"
	"database/sql"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/minio/minio-go/v7"
	"github.com/sirupsen/logrus"
)

type ProcessingService struct {
	services *Services
	logger   *logrus.Entry
}

type FileRecord struct {
	ID          int64
	Path        string
	Size        int64
	ContentType string
	Status      string
}

type ChunkRecord struct {
	FileID       int64
	ChunkIndex   int
	Content      string
	VectorID     string
}

func NewProcessingService(services *Services) *ProcessingService {
	return &ProcessingService{
		services: services,
		logger:   logrus.WithField("service", "processing"),
	}
}

func (p *ProcessingService) ProcessFile(filePath, contentType string, size int64) error {
	p.logger.Infof("Processing file: %s", filePath)

	// Check if file type is supported
	if !p.isSupported(filePath, contentType) {
		p.logger.Infof("File type not supported for processing: %s", filePath)
		return nil
	}

	// Create file record
	fileID, err := p.createFileRecord(filePath, contentType, size)
	if err != nil {
		return fmt.Errorf("failed to create file record: %w", err)
	}

	// Create processing job
	jobID, err := p.createProcessingJob(fileID)
	if err != nil {
		return fmt.Errorf("failed to create processing job: %w", err)
	}

	// Update job status to processing
	if err := p.updateJobStatus(jobID, "processing", ""); err != nil {
		return fmt.Errorf("failed to update job status: %w", err)
	}

	// Extract text content
	content, err := p.extractContent(filePath)
	if err != nil {
		p.updateJobStatus(jobID, "failed", err.Error())
		return fmt.Errorf("failed to extract content: %w", err)
	}

	// Chunk the content
	chunks := p.chunkText(content)
	if len(chunks) == 0 {
		p.logger.Warnf("No chunks generated for file: %s", filePath)
		p.updateJobStatus(jobID, "completed", "")
		p.updateFileStatus(fileID, "completed")
		return nil
	}

	// Process chunks and store vectors
	for i, chunk := range chunks {
		if err := p.processChunk(fileID, filePath, i, chunk); err != nil {
			p.logger.Errorf("Failed to process chunk %d for file %s: %v", i, filePath, err)
			// Continue with other chunks instead of failing completely
		}
	}

	// Update statuses
	if err := p.updateJobStatus(jobID, "completed", ""); err != nil {
		p.logger.Errorf("Failed to update job status: %v", err)
	}

	if err := p.updateFileStatus(fileID, "completed"); err != nil {
		p.logger.Errorf("Failed to update file status: %v", err)
	}

	p.logger.Infof("Successfully processed file: %s (%d chunks)", filePath, len(chunks))
	return nil
}

func (p *ProcessingService) CleanupFile(filePath string) error {
	p.logger.Infof("Cleaning up file: %s", filePath)

	// Get file ID
	var fileID int64
	err := p.services.MySQL.QueryRow("SELECT id FROM files WHERE path = ?", filePath).Scan(&fileID)
	if err != nil {
		if err == sql.ErrNoRows {
			p.logger.Warnf("File not found in database: %s", filePath)
			return nil
		}
		return fmt.Errorf("failed to get file ID: %w", err)
	}

	// Get vector IDs to delete from Qdrant
	rows, err := p.services.MySQL.Query("SELECT vector_id FROM chunks WHERE file_id = ? AND vector_id IS NOT NULL", fileID)
	if err != nil {
		return fmt.Errorf("failed to get vector IDs: %w", err)
	}
	defer rows.Close()

	var vectorIDs []string
	for rows.Next() {
		var vectorID string
		if err := rows.Scan(&vectorID); err != nil {
			continue
		}
		vectorIDs = append(vectorIDs, vectorID)
	}

	// Delete vectors from Qdrant
	if len(vectorIDs) > 0 {
		if err := p.services.Qdrant.DeletePoints(vectorIDs); err != nil {
			p.logger.Errorf("Failed to delete vectors from Qdrant: %v", err)
		}
	}

	// Delete file record (cascades to chunks and jobs)
	if _, err := p.services.MySQL.Exec("DELETE FROM files WHERE id = ?", fileID); err != nil {
		return fmt.Errorf("failed to delete file record: %w", err)
	}

	p.logger.Infof("Successfully cleaned up file: %s", filePath)
	return nil
}
EOF

# Continue processing service implementation
cat >> internal/services/processing.go << 'EOF'

func (p *ProcessingService) isSupported(filePath, contentType string) bool {
	supportedTypes := p.services.Config.Processing.SupportedTypes

	// Check by file extension
	for _, ext := range supportedTypes {
		if strings.HasSuffix(strings.ToLower(filePath), ext) {
			return true
		}
	}

	// Check by content type
	supportedContentTypes := []string{
		"text/plain",
		"text/markdown",
		"application/pdf",
		"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
	}

	for _, ct := range supportedContentTypes {
		if contentType == ct {
			return true
		}
	}

	return false
}

func (p *ProcessingService) createFileRecord(path, contentType string, size int64) (int64, error) {
	query := `
		INSERT INTO files (path, size, content_type, status) 
		VALUES (?, ?, ?, 'processing')
		ON DUPLICATE KEY UPDATE 
		size = VALUES(size), 
		content_type = VALUES(content_type), 
		status = 'processing',
		updated_at = CURRENT_TIMESTAMP
	`

	result, err := p.services.MySQL.Exec(query, path, size, contentType)
	if err != nil {
		return 0, err
	}

	// For INSERT ... ON DUPLICATE KEY UPDATE, we need to get the ID differently
	id, err := result.LastInsertId()
	if err != nil || id == 0 {
		// If LastInsertId doesn't work (because it was an update), query for the ID
		err = p.services.MySQL.QueryRow("SELECT id FROM files WHERE path = ?", path).Scan(&id)
		if err != nil {
			return 0, err
		}
	}

	return id, nil
}

func (p *ProcessingService) createProcessingJob(fileID int64) (int64, error) {
	result, err := p.services.MySQL.Exec(
		"INSERT INTO processing_jobs (file_id, status) VALUES (?, 'pending')",
		fileID,
	)
	if err != nil {
		return 0, err
	}

	return result.LastInsertId()
}

func (p *ProcessingService) updateJobStatus(jobID int64, status, errorMessage string) error {
	_, err := p.services.MySQL.Exec(
		"UPDATE processing_jobs SET status = ?, error_message = ?, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
		status, errorMessage, jobID,
	)
	return err
}

func (p *ProcessingService) updateFileStatus(fileID int64, status string) error {
	_, err := p.services.MySQL.Exec(
		"UPDATE files SET status = ?, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
		status, fileID,
	)
	return err
}

func (p *ProcessingService) extractContent(filePath string) (string, error) {
	ctx := context.Background()
	
	// Get object from MinIO
	object, err := p.services.MinIO.GetObject(ctx, p.services.Config.MinIO.Bucket, filePath, minio.GetObjectOptions{})
	if err != nil {
		return "", fmt.Errorf("failed to get object from MinIO: %w", err)
	}
	defer object.Close()

	// Read content
	content, err := io.ReadAll(object)
	if err != nil {
		return "", fmt.Errorf("failed to read object content: %w", err)
	}

	// For now, assume text content. In a full implementation, you'd add
	// PDF, DOCX parsing here using libraries like:
	// - github.com/ledongthuc/pdf for PDF
	// - github.com/nguyenthenguyen/docx for DOCX
	
	return string(content), nil
}

func (p *ProcessingService) chunkText(text string) []string {
	chunkSize := p.services.Config.Processing.ChunkSize
	chunkOverlap := p.services.Config.Processing.ChunkOverlap

	// Simple word-based chunking
	words := strings.Fields(text)
	if len(words) == 0 {
		return nil
	}

	var chunks []string
	start := 0

	for start < len(words) {
		end := start + chunkSize
		if end > len(words) {
			end = len(words)
		}

		chunk := strings.Join(words[start:end], " ")
		chunks = append(chunks, chunk)

		// Move start position with overlap
		start = end - chunkOverlap
		if start <= 0 {
			start = end
		}

		// If we've covered all words, break
		if end == len(words) {
			break
		}
	}

	return chunks
}

func (p *ProcessingService) processChunk(fileID int64, filePath string, chunkIndex int, content string) error {
	// Generate embedding
	embedding, err := p.services.Ollama.GetEmbedding(content)
	if err != nil {
		return fmt.Errorf("failed to generate embedding: %w", err)
	}

	// Create unique vector ID
	vectorID := fmt.Sprintf("file_%d_chunk_%d", fileID, chunkIndex)

	// Store in Qdrant
	points := []Point{
		{
			ID:     vectorID,
			Vector: embedding,
			Payload: map[string]interface{}{
				"file_id":     fileID,
				"file_path":   filePath,
				"chunk_index": chunkIndex,
				"content":     content,
				"timestamp":   time.Now().Unix(),
			},
		},
	}

	if err := p.services.Qdrant.UpsertPoints(points); err != nil {
		return fmt.Errorf("failed to store vector: %w", err)
	}

	// Store chunk metadata in MySQL
	contentPreview := content
	if len(contentPreview) > 500 {
		contentPreview = contentPreview[:500] + "..."
	}

	_, err = p.services.MySQL.Exec(
		"INSERT INTO chunks (file_id, chunk_index, vector_id, content_preview) VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE vector_id = VALUES(vector_id), content_preview = VALUES(content_preview)",
		fileID, chunkIndex, vectorID, contentPreview,
	)

	return err
}
EOF

echo -e "${GREEN}✅ Service files created!${NC}"
echo -e "${YELLOW}📦 Running go mod tidy...${NC}"

# Download any missing dependencies
go mod tidy

echo -e "${GREEN}🎉 All service files completed!${NC}"
echo -e "${YELLOW}📁 Full project structure:${NC}"
find . -name "*.go" -o -name "*.yaml" -o -name "go.mod" | head -20

echo -e "${GREEN}🚀 Ready to complete setup with handlers!${NC}"
