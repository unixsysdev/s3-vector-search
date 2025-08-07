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
