package services

import (
	"context"
	"database/sql"
	"fmt"
	"io"
	"strings"
	"time"
	"path/filepath"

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
	VectorID     int64
}

func NewProcessingService(services *Services) *ProcessingService {
	return &ProcessingService{
		services: services,
		logger:   logrus.WithField("service", "processing"),
	}
}

func (p *ProcessingService) ProcessFile(filePath, contentType string, size int64) error {
	p.logger.Infof("Processing file: %s (type: %s)", filePath, contentType)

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

	// Extract text content based on file type
	content, err := p.extractContentByType(filePath, contentType)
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
		var vectorID int64
		if err := rows.Scan(&vectorID); err != nil {
			continue
		}
		vectorIDs = append(vectorIDs, fmt.Sprintf("%d", vectorID))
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

func (p *ProcessingService) isSupported(filePath, contentType string) bool {
	supportedTypes := p.services.Config.Processing.SupportedTypes

	// Check by file extension
	ext := strings.ToLower(filepath.Ext(filePath))
	for _, supportedExt := range supportedTypes {
		if ext == supportedExt {
			return true
		}
	}

	// Check by content type
	supportedContentTypes := []string{
		"text/plain",
		"text/markdown",
		"application/pdf",
		"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
		"application/msword",
	}

	for _, ct := range supportedContentTypes {
		if contentType == ct {
			return true
		}
	}

	return false
}

func (p *ProcessingService) extractContentByType(filePath, contentType string) (string, error) {
	ctx := context.Background()
	
	// Get object from MinIO
	object, err := p.services.MinIO.GetObject(ctx, p.services.Config.MinIO.Bucket, filePath, minio.GetObjectOptions{})
	if err != nil {
		return "", fmt.Errorf("failed to get object from MinIO: %w", err)
	}
	defer object.Close()

	// Determine file type by extension
	ext := strings.ToLower(filepath.Ext(filePath))
	
	switch ext {
	case ".pdf":
		return p.extractFromPDF(object, filePath)
	case ".docx":
		return p.extractFromDOCX(object, filePath)
	case ".txt", ".md":
		return p.extractFromText(object)
	default:
		// For now, try text extraction as fallback
		content, err := p.extractFromText(object)
		if err == nil && strings.TrimSpace(content) != "" {
			return content, nil
		}
		return "", fmt.Errorf("unsupported file type: %s", ext)
	}
}

func (p *ProcessingService) extractFromPDF(reader io.Reader, filePath string) (string, error) {
	// For now, create a placeholder that indicates PDF processing capability
	// In production, you would integrate with a PDF parsing library
	p.logger.Warnf("PDF processing not fully implemented yet for %s", filePath)
	
	// Try to read as text first (might work for some simple PDFs)
	data, err := io.ReadAll(reader)
	if err != nil {
		return "", fmt.Errorf("failed to read PDF data: %w", err)
	}

	// Basic text extraction attempt (this won't work for most PDFs)
	text := string(data)
	if len(text) > 100 && strings.Contains(text, "PDF") {
		// Extract any readable text portions
		var extractedText strings.Builder
		lines := strings.Split(text, "\n")
		for _, line := range lines {
			cleaned := strings.TrimSpace(line)
			if len(cleaned) > 0 && isPrintableText(cleaned) {
				extractedText.WriteString(cleaned)
				extractedText.WriteString(" ")
			}
		}
		
		result := extractedText.String()
		if len(strings.TrimSpace(result)) > 50 {
			return result, nil
		}
	}

	// Return a placeholder content for demo purposes
	return fmt.Sprintf("PDF Document: %s (Content extraction requires PDF parsing library)", filePath), nil
}

func (p *ProcessingService) extractFromDOCX(reader io.Reader, filePath string) (string, error) {
	// For now, create a placeholder that indicates DOCX processing capability
	p.logger.Warnf("DOCX processing not fully implemented yet for %s", filePath)
	
	// Return a placeholder content for demo purposes
	return fmt.Sprintf("DOCX Document: %s (Content extraction requires DOCX parsing library)", filePath), nil
}

func (p *ProcessingService) extractFromText(reader io.Reader) (string, error) {
	content, err := io.ReadAll(reader)
	if err != nil {
		return "", fmt.Errorf("failed to read text content: %w", err)
	}
	
	return string(content), nil
}

// Helper function to check if text is printable
func isPrintableText(text string) bool {
	if len(text) < 3 {
		return false
	}
	
	printableCount := 0
	for _, r := range text {
		if r >= 32 && r <= 126 || r == 9 || r == 10 || r == 13 { // Printable ASCII + tab/newline
			printableCount++
		}
	}
	
	return float64(printableCount)/float64(len(text)) > 0.7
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
	vectorID := fileID*10000 + int64(chunkIndex)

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
