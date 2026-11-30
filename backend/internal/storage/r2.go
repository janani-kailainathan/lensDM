// Package storage issues presigned Cloudflare R2 (S3-compatible) upload URLs.
//
// Media bytes never pass through this server: clients PUT directly to R2
// using a short-lived signed URL and then report the object key back.
package storage

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	awshttp "github.com/aws/aws-sdk-go-v2/aws/transport/http"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/google/uuid"

	"lensdm/internal/httpx"
)

// Purpose namespaces uploaded objects.
type Purpose string

const (
	PurposePost Purpose = "post"
	PurposeChat Purpose = "chat"
)

// allowedTypes maps accepted MIME types to file extensions.
var allowedTypes = map[string]string{
	"image/webp": "webp",
	"audio/aac":  "aac",
}

// keyPattern matches keys produced by PresignUpload, e.g.
// post/2026/11/25/0192f0c4-....webp
var keyPattern = regexp.MustCompile(`^(post|chat)/\d{4}/\d{2}/\d{2}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(webp|aac)$`)

var (
	ErrInvalidFileType = errors.New(`file_type must be "image/webp" or "audio/aac"`)
	ErrInvalidPurpose  = errors.New(`purpose must be "post" or "chat"`)
)

// Config configures the R2 client.
type Config struct {
	Endpoint        string
	Region          string
	AccessKeyID     string
	SecretAccessKey string
	Bucket          string
	PublicBaseURL   string
	UsePathStyle    bool
	URLTTL          time.Duration
}

// R2 wraps an S3 client pointed at Cloudflare R2.
type R2 struct {
	client        *s3.Client
	presigner     *s3.PresignClient
	bucket        string
	publicBaseURL string
	ttl           time.Duration

	now   func() time.Time
	newID func() (uuid.UUID, error)
}

// New builds an R2 client. It performs no network I/O.
func New(cfg Config) (*R2, error) {
	switch {
	case cfg.Endpoint == "":
		return nil, errors.New("storage: endpoint is required")
	case cfg.AccessKeyID == "" || cfg.SecretAccessKey == "":
		return nil, errors.New("storage: access key id and secret are required")
	case cfg.Bucket == "":
		return nil, errors.New("storage: bucket is required")
	case cfg.PublicBaseURL == "":
		return nil, errors.New("storage: public base URL is required")
	case cfg.URLTTL <= 0:
		return nil, errors.New("storage: URL TTL must be positive")
	}
	region := cfg.Region
	if region == "" {
		region = "auto"
	}

	awsCfg := aws.Config{
		Region:      region,
		Credentials: credentials.NewStaticCredentialsProvider(cfg.AccessKeyID, cfg.SecretAccessKey, ""),
		// Only send/verify checksums when an operation requires them. Default
		// CRC32 trailers would otherwise leak into presigned URLs and some
		// S3-compatible stores reject them.
		RequestChecksumCalculation: aws.RequestChecksumCalculationWhenRequired,
		ResponseChecksumValidation: aws.ResponseChecksumValidationWhenRequired,
	}
	client := s3.NewFromConfig(awsCfg, func(o *s3.Options) {
		o.BaseEndpoint = aws.String(cfg.Endpoint)
		o.UsePathStyle = cfg.UsePathStyle
	})

	return &R2{
		client:        client,
		presigner:     s3.NewPresignClient(client),
		bucket:        cfg.Bucket,
		publicBaseURL: strings.TrimRight(cfg.PublicBaseURL, "/"),
		ttl:           cfg.URLTTL,
		now:           time.Now,
		newID:         uuid.NewV7,
	}, nil
}

// UploadURL is returned to clients so they can PUT the object directly.
type UploadURL struct {
	UploadURL string            `json:"upload_url"`
	Method    string            `json:"method"`
	Headers   map[string]string `json:"headers"`
	ObjectKey string            `json:"object_key"`
	PublicURL string            `json:"public_url"`
	ExpiresAt time.Time         `json:"expires_at"`
}

// PresignUpload returns a short-lived PUT URL for a new object. Content-Type
// is part of the signature, so the client must send exactly fileType.
func (r *R2) PresignUpload(ctx context.Context, fileType string, purpose Purpose) (UploadURL, error) {
	ext, ok := allowedTypes[fileType]
	if !ok {
		return UploadURL{}, ErrInvalidFileType
	}
	if purpose != PurposePost && purpose != PurposeChat {
		return UploadURL{}, ErrInvalidPurpose
	}

	id, err := r.newID()
	if err != nil {
		return UploadURL{}, fmt.Errorf("generate object id: %w", err)
	}
	now := r.now().UTC()
	key := fmt.Sprintf("%s/%s/%s.%s", purpose, now.Format("2006/01/02"), id, ext)

	req, err := r.presigner.PresignPutObject(ctx, &s3.PutObjectInput{
		Bucket:      aws.String(r.bucket),
		Key:         aws.String(key),
		ContentType: aws.String(fileType),
	}, s3.WithPresignExpires(r.ttl))
	if err != nil {
		return UploadURL{}, fmt.Errorf("presign put object: %w", err)
	}

	return UploadURL{
		UploadURL: req.URL,
		Method:    req.Method,
		Headers:   map[string]string{"Content-Type": fileType},
		ObjectKey: key,
		PublicURL: r.PublicURL(key),
		ExpiresAt: now.Add(r.ttl),
	}, nil
}

// PublicURL returns the CDN URL for an object key.
func (r *R2) PublicURL(key string) string {
	return r.publicBaseURL + "/" + key
}

// ObjectExists reports whether key has been uploaded (HEAD request).
func (r *R2) ObjectExists(ctx context.Context, key string) (bool, error) {
	_, err := r.client.HeadObject(ctx, &s3.HeadObjectInput{
		Bucket: aws.String(r.bucket),
		Key:    aws.String(key),
	})
	if err == nil {
		return true, nil
	}
	var respErr *awshttp.ResponseError
	if errors.As(err, &respErr) && respErr.HTTPStatusCode() == http.StatusNotFound {
		return false, nil
	}
	return false, fmt.Errorf("head object %q: %w", key, err)
}

// ValidKey reports whether key was minted by PresignUpload for purpose.
// It stops clients from attaching arbitrary bucket paths to posts/messages.
func ValidKey(key string, purpose Purpose) bool {
	return keyPattern.MatchString(key) && strings.HasPrefix(key, string(purpose)+"/")
}

// UploadURLRequest is the body of POST /api/v1/upload-url.
type UploadURLRequest struct {
	FileType string  `json:"file_type"`
	Purpose  Purpose `json:"purpose"`
}

// HandleUploadURL serves POST /api/v1/upload-url.
func (r *R2) HandleUploadURL(w http.ResponseWriter, req *http.Request) {
	var body UploadURLRequest
	if err := httpx.DecodeJSON(w, req, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, err.Error())
		return
	}
	out, err := r.PresignUpload(req.Context(), body.FileType, body.Purpose)
	switch {
	case errors.Is(err, ErrInvalidFileType), errors.Is(err, ErrInvalidPurpose):
		httpx.Error(w, http.StatusBadRequest, err.Error())
	case err != nil:
		slog.ErrorContext(req.Context(), "presign upload", "error", err)
		httpx.Error(w, http.StatusInternalServerError, "could not create upload URL")
	default:
		httpx.WriteJSON(w, http.StatusOK, out)
	}
}
