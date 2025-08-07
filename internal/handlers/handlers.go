package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gorilla/mux"
	"github.com/minio/minio-go/v7"
	"github.com/sirupsen/logrus"

	"s3-vector-store/internal/services"
)

type Handler struct {
	services *services.Services
	logger   *logrus.Entry
}

type HealthStatus struct {
	Status    string            `json:"status"`
	Timestamp string            `json:"timestamp"`
	Services  map[string]string `json:"services"`
}

type FileInfo struct {
	ID          int64     `json:"id"`
	Path        string    `json:"path"`
	Size        int64     `json:"size"`
	ContentType string    `json:"content_type"`
	Status      string    `json:"status"`
	CreatedAt   time.Time `json:"created_at"`
	UpdatedAt   time.Time `json:"updated_at"`
}

type SearchRequest struct {
	Query  string `json:"query"`
	Limit  int    `json:"limit,omitempty"`
}

type SearchResponse struct {
	Results []SearchResult `json:"results"`
}

type SearchResult struct {
	FileID      int64   `json:"file_id"`
	FilePath    string  `json:"file_path"`
	ChunkIndex  int     `json:"chunk_index"`
	Content     string  `json:"content"`
	Score       float64 `json:"score"`
}

func NewHandler(services *services.Services, logger *logrus.Entry) *Handler {
	return &Handler{
		services: services,
		logger:   logger,
	}
}

// Health check endpoint
func (h *Handler) HealthCheck(w http.ResponseWriter, r *http.Request) {
	services := make(map[string]string)

	// Check MinIO
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	
	_, err := h.services.MinIO.ListBuckets(ctx)
	if err != nil {
		services["minio"] = "unhealthy: " + err.Error()
	} else {
		services["minio"] = "healthy"
	}

	// Check MySQL
	err = h.services.MySQL.Ping()
	if err != nil {
		services["mysql"] = "unhealthy: " + err.Error()
	} else {
		services["mysql"] = "healthy"
	}

	// Check Qdrant
	err = h.services.Qdrant.HealthCheck()
	if err != nil {
		services["qdrant"] = "unhealthy: " + err.Error()
	} else {
		services["qdrant"] = "healthy"
	}

	// Check Ollama
	err = h.services.Ollama.HealthCheck()
	if err != nil {
		services["ollama"] = "unhealthy: " + err.Error()
	} else {
		services["ollama"] = "healthy"
	}

	// Determine overall status
	status := "healthy"
	for _, serviceStatus := range services {
		if strings.HasPrefix(serviceStatus, "unhealthy") {
			status = "unhealthy"
			break
		}
	}

	response := HealthStatus{
		Status:    status,
		Timestamp: time.Now().Format(time.RFC3339),
		Services:  services,
	}

	w.Header().Set("Content-Type", "application/json")
	if status == "unhealthy" {
		w.WriteHeader(http.StatusServiceUnavailable)
	}
	json.NewEncoder(w).Encode(response)
}

// S3 API Handlers

func (h *Handler) ListObjects(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]

	ctx := r.Context()
	
	// Forward to MinIO
	objectCh := h.services.MinIO.ListObjects(ctx, bucket, minio.ListObjectsOptions{
		Recursive: true,
	})

	// Convert to S3 ListBucketResult XML format (simplified)
	w.Header().Set("Content-Type", "application/xml")
	w.WriteHeader(http.StatusOK)

	fmt.Fprintf(w, `<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
    <n>%s</n>
    <IsTruncated>false</IsTruncated>
`, bucket)

	for object := range objectCh {
		if object.Err != nil {
			h.logger.Errorf("Error listing objects: %v", object.Err)
			continue
		}

		fmt.Fprintf(w, `    <Contents>
        <Key>%s</Key>
        <LastModified>%s</LastModified>
        <Size>%d</Size>
    </Contents>
`, object.Key, object.LastModified.Format(time.RFC3339), object.Size)
	}

	fmt.Fprintf(w, `</ListBucketResult>`)
}

func (h *Handler) GetObject(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]
	key := vars["key"]

	ctx := r.Context()
	
	object, err := h.services.MinIO.GetObject(ctx, bucket, key, minio.GetObjectOptions{})
	if err != nil {
		h.logger.Errorf("Failed to get object %s/%s: %v", bucket, key, err)
		http.Error(w, "Object not found", http.StatusNotFound)
		return
	}
	defer object.Close()

	// Get object info for headers
	stat, err := object.Stat()
	if err != nil {
		h.logger.Errorf("Failed to stat object %s/%s: %v", bucket, key, err)
		http.Error(w, "Object not found", http.StatusNotFound)
		return
	}

	// Set appropriate headers
	w.Header().Set("Content-Length", strconv.FormatInt(stat.Size, 10))
	w.Header().Set("Content-Type", stat.ContentType)
	w.Header().Set("Last-Modified", stat.LastModified.Format(http.TimeFormat))
	w.Header().Set("ETag", stat.ETag)

	// Copy object data to response
	_, err = io.Copy(w, object)
	if err != nil {
		h.logger.Errorf("Failed to copy object data: %v", err)
	}
}

func (h *Handler) PutObject(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]
	key := vars["key"]

	ctx := r.Context()

	// Get content type
	contentType := r.Header.Get("Content-Type")
	if contentType == "" {
		contentType = "application/octet-stream"
	}

	// Upload to MinIO
	info, err := h.services.MinIO.PutObject(ctx, bucket, key, r.Body, r.ContentLength, minio.PutObjectOptions{
		ContentType: contentType,
	})
	if err != nil {
		h.logger.Errorf("Failed to put object %s/%s: %v", bucket, key, err)
		http.Error(w, "Failed to upload object", http.StatusInternalServerError)
		return
	}

	// Trigger background processing
	go func() {
		if err := h.services.Processor.ProcessFile(key, contentType, info.Size); err != nil {
			h.logger.Errorf("Failed to process file %s: %v", key, err)
		}
	}()

	// Return S3-compatible response
	w.Header().Set("ETag", info.ETag)
	w.WriteHeader(http.StatusOK)
}

func (h *Handler) DeleteObject(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]
	key := vars["key"]

	ctx := r.Context()

	// Delete from MinIO
	err := h.services.MinIO.RemoveObject(ctx, bucket, key, minio.RemoveObjectOptions{})
	if err != nil {
		h.logger.Errorf("Failed to delete object %s/%s: %v", bucket, key, err)
		http.Error(w, "Failed to delete object", http.StatusInternalServerError)
		return
	}

	// Cleanup vectors and metadata
	go func() {
		if err := h.services.Processor.CleanupFile(key); err != nil {
			h.logger.Errorf("Failed to cleanup file %s: %v", key, err)
		}
	}()

	w.WriteHeader(http.StatusNoContent)
}

func (h *Handler) HeadObject(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]
	key := vars["key"]

	ctx := r.Context()
	
	stat, err := h.services.MinIO.StatObject(ctx, bucket, key, minio.StatObjectOptions{})
	if err != nil {
		h.logger.Errorf("Failed to stat object %s/%s: %v", bucket, key, err)
		http.Error(w, "Object not found", http.StatusNotFound)
		return
	}

	// Set headers without body
	w.Header().Set("Content-Length", strconv.FormatInt(stat.Size, 10))
	w.Header().Set("Content-Type", stat.ContentType)
	w.Header().Set("Last-Modified", stat.LastModified.Format(http.TimeFormat))
	w.Header().Set("ETag", stat.ETag)
	w.WriteHeader(http.StatusOK)
}

func (h *Handler) CreateBucket(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]

	ctx := r.Context()

	err := h.services.MinIO.MakeBucket(ctx, bucket, minio.MakeBucketOptions{})
	if err != nil {
		h.logger.Errorf("Failed to create bucket %s: %v", bucket, err)
		http.Error(w, "Failed to create bucket", http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusOK)
}

func (h *Handler) DeleteBucket(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	bucket := vars["bucket"]

	ctx := r.Context()

	err := h.services.MinIO.RemoveBucket(ctx, bucket)
	if err != nil {
		h.logger.Errorf("Failed to delete bucket %s: %v", bucket, err)
		http.Error(w, "Failed to delete bucket", http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

// Management API Handlers

func (h *Handler) ListFiles(w http.ResponseWriter, r *http.Request) {
	query := `
		SELECT id, path, size, content_type, status, created_at, updated_at 
		FROM files 
		ORDER BY created_at DESC 
		LIMIT 100
	`

	rows, err := h.services.MySQL.Query(query)
	if err != nil {
		h.logger.Errorf("Failed to query files: %v", err)
		http.Error(w, "Failed to retrieve files", http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	var files []FileInfo
	for rows.Next() {
		var file FileInfo
		err := rows.Scan(&file.ID, &file.Path, &file.Size, &file.ContentType, 
			&file.Status, &file.CreatedAt, &file.UpdatedAt)
		if err != nil {
			h.logger.Errorf("Failed to scan file row: %v", err)
			continue
		}
		files = append(files, file)
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(files)
}

func (h *Handler) GetFileStatus(w http.ResponseWriter, r *http.Request) {
	vars := mux.Vars(r)
	idStr := vars["id"]
	
	id, err := strconv.ParseInt(idStr, 10, 64)
	if err != nil {
		http.Error(w, "Invalid file ID", http.StatusBadRequest)
		return
	}

	query := `
		SELECT id, path, size, content_type, status, created_at, updated_at 
		FROM files 
		WHERE id = ?
	`

	var file FileInfo
	err = h.services.MySQL.QueryRow(query, id).Scan(
		&file.ID, &file.Path, &file.Size, &file.ContentType,
		&file.Status, &file.CreatedAt, &file.UpdatedAt,
	)
	if err != nil {
		h.logger.Errorf("Failed to get file status: %v", err)
		http.Error(w, "File not found", http.StatusNotFound)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(file)
}

func (h *Handler) SearchDocuments(w http.ResponseWriter, r *http.Request) {
	var searchReq SearchRequest
	if err := json.NewDecoder(r.Body).Decode(&searchReq); err != nil {
		http.Error(w, "Invalid request body", http.StatusBadRequest)
		return
	}

	if searchReq.Query == "" {
		http.Error(w, "Query is required", http.StatusBadRequest)
		return
	}

	if searchReq.Limit <= 0 {
		searchReq.Limit = 10
	}

	// Get query embedding
	queryVector, err := h.services.Ollama.GetEmbedding(searchReq.Query)
	if err != nil {
		h.logger.Errorf("Failed to get query embedding: %v", err)
		http.Error(w, "Failed to process query", http.StatusInternalServerError)
		return
	}

	// Search in Qdrant
	searchResults, err := h.services.Qdrant.Search(queryVector, searchReq.Limit)
	if err != nil {
		h.logger.Errorf("Failed to search vectors: %v", err)
		http.Error(w, "Failed to search", http.StatusInternalServerError)
		return
	}

	// Convert to response format
	var results []SearchResult
	for _, result := range searchResults {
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
